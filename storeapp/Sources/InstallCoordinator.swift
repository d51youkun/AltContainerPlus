//
//  InstallCoordinator.swift
//  AltContainer integrated store
//
//  Drives the UI side of installing: download (or pick) an IPA,
//  prepare it for the metadata screen, then sign + install it with
//  progress reporting. Also implements refresh for apps this store
//  installed before (their original IPAs are cached).
//

import Foundation

@MainActor
final class InstallCoordinator: ObservableObject {
    @Published var preparedApp: PreparedApp?
    @Published var sourceApp: SourceApp?
    @Published var showDetail = false

    @Published var isWorking = false
    @Published var statusText: String?
    @Published var progress: Double = 0
    @Published var errorMessage: String?
    @Published var completionMessage: String?

    private var originalIPAURL: URL?
    private let pipeline = SigningPipeline()

    // MARK: Prepare

    func prepareFromSourceApp(_ app: SourceApp) {
        guard let version = app.latestVersion, let url = URL(string: version.downloadURL) else {
            errorMessage = "ダウンロードURLがありません。"
            return
        }
        sourceApp = app
        Task {
            isWorking = true
            statusText = "ダウンロードしています…"
            defer { isWorking = false }
            do {
                let (downloaded, _) = try await URLSession.shared.download(from: url)
                let local = FileManager.default.temporaryDirectory.appendingPathComponent("\(app.bundleIdentifier).ipa")
                try? FileManager.default.removeItem(at: local)
                try FileManager.default.moveItem(at: downloaded, to: local)
                try await prepare(ipaURL: local)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func prepareFromLocalIPA(_ url: URL) {
        sourceApp = nil
        Task {
            isWorking = true
            defer { isWorking = false }
            do {
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                let local = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
                try? FileManager.default.removeItem(at: local)
                try FileManager.default.copyItem(at: url, to: local)
                try await prepare(ipaURL: local)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func prepare(ipaURL: URL) async throws {
        statusText = "アプリを読み込んでいます…"
        let prepared = try pipeline.prepare(ipaURL: ipaURL)
        originalIPAURL = ipaURL
        preparedApp = prepared
        showDetail = true
    }

    func dismissDetail() {
        showDetail = false
        preparedApp?.cleanup()
        preparedApp = nil
        originalIPAURL = nil
    }

    // MARK: Install

    func install(method: SigningMethod, bundleIDOverride: String?, accountStore: AccountStore, importedStore: ImportedCertificateStore) {
        guard let preparedApp, let originalIPAURL else { return }
        Task {
            isWorking = true
            progress = 0
            defer { isWorking = false }
            do {
                if let bundleIDOverride, bundleIDOverride != preparedApp.bundleID {
                    statusText = "バンドルIDを変更しています…"
                    try pipeline.rewriteBundleID(prepared: preparedApp, newBundleID: bundleIDOverride)
                }
                try await pipeline.sign(
                    prepared: preparedApp,
                    method: method,
                    accountStore: accountStore,
                    importedStore: importedStore,
                    progress: { [weak self] text in
                        Task { @MainActor in
                            self?.statusText = text
                        }
                    }
                )
                try await pipeline.packageAndInstall(prepared: preparedApp) { [weak self] text, fraction in
                    Task { @MainActor in
                        self?.statusText = text
                        self?.progress = fraction
                    }
                }
                // Cache the original IPA + signing method for refresh.
                let installedBundleID = bundleIDOverride ?? preparedApp.bundleID
                try RefreshRegistry.register(bundleID: installedBundleID, name: preparedApp.name, method: method, originalIPA: originalIPAURL)
                completionMessage = "「\(preparedApp.name)」をインストールしました。"
                dismissDetail()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Refresh

    /// Core of a single refresh: re-signs the cached IPA and
    /// reinstalls it. Throws on failure. Shared by the one-tap
    /// refresh and by refreshAll().
    func performRefresh(record: RefreshRegistry.Record, accountStore: AccountStore, importedStore: ImportedCertificateStore) async throws {
        let cached = RefreshRegistry.cacheDirectory.appendingPathComponent(record.cachedIPAName)
        guard FileManager.default.fileExists(atPath: cached.path) else {
            throw NSError(domain: "StickContainer", code: -30, userInfo: [NSLocalizedDescriptionKey: "キャッシュしたIPAが見つかりません。再度インストールしてください。"])
        }
        let prepared = try pipeline.prepare(ipaURL: cached)
        defer { prepared.cleanup() }
        // Apps adopted from another installer (see refreshAdoptable)
        // keep their on-device bundle ID, which can differ from the
        // cached IPA's own ID by a team suffix; re-apply it so the
        // refresh lands on the same app, not a second copy.
        if prepared.bundleID != record.bundleID {
            try pipeline.rewriteBundleID(prepared: prepared, newBundleID: record.bundleID)
        }
        let method = SigningMethod(rawValue: record.method) ?? .appleID
        try await pipeline.sign(
            prepared: prepared,
            method: method,
            accountStore: accountStore,
            importedStore: importedStore,
            progress: { [weak self] text in
                Task { @MainActor in
                    self?.statusText = text
                }
            }
        )
        try await pipeline.packageAndInstall(prepared: prepared) { [weak self] text, fraction in
            Task { @MainActor in
                self?.statusText = text
                self?.progress = fraction
            }
        }
        RefreshRegistry.touch(bundleID: record.bundleID)
    }

    func refresh(record: RefreshRegistry.Record, accountStore: AccountStore, importedStore: ImportedCertificateStore) {
        Task {
            isWorking = true
            progress = 0
            defer { isWorking = false }
            do {
                try await performRefresh(record: record, accountStore: accountStore, importedStore: importedStore)
                completionMessage = "「\(record.name)」をリフレッシュしました。"
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Refresh for an app that is on the device but was NOT
    /// installed by this store (e.g. sideloaded through E-Sign):
    /// downloads the newest IPA from the app's source, signs it,
    /// and installs it over the existing app under the SAME
    /// (on-device) bundle ID, so the app and its data carry over.
    /// The app is registered afterwards, so later refreshes run
    /// from the cached IPA like any store-managed app. This is
    /// what gives "My Apps" real refresh targets for apps the
    /// user already has — most importantly StickContainer itself.
    func refreshAdoptable(installed: DeviceLink.InstalledAppInfo, sourceApp: SourceApp, accountStore: AccountStore, importedStore: ImportedCertificateStore) {
        guard let version = sourceApp.latestVersion, let url = URL(string: version.downloadURL) else {
            errorMessage = "ダウンロードURLがありません。"
            return
        }
        Task {
            isWorking = true
            progress = 0
            defer { isWorking = false }
            do {
                statusText = "ダウンロードしています…"
                let (downloaded, _) = try await URLSession.shared.download(from: url)
                let local = FileManager.default.temporaryDirectory.appendingPathComponent("\(sourceApp.bundleIdentifier).ipa")
                try? FileManager.default.removeItem(at: local)
                try FileManager.default.moveItem(at: downloaded, to: local)

                let prepared = try pipeline.prepare(ipaURL: local)
                defer { prepared.cleanup() }
                if installed.bundleID != prepared.bundleID {
                    statusText = "バンドルIDを変更しています…"
                    try pipeline.rewriteBundleID(prepared: prepared, newBundleID: installed.bundleID)
                }
                // The imported pair (e.g. from E-Sign) is the
                // primary signing source whenever its profile
                // covers the on-device bundle ID — per the user's
                // setup, that pair is what everything should
                // complete with. The Apple ID flow is the fallback
                // (it also renews profiles). Until 9.1.0 a
                // signed-in user always took the Apple ID path,
                // which died with error 7460 when the team already
                // had a certificate whose key was lost.
                let method: SigningMethod
                if let pair = importedStore.signingPair(),
                   SigningPipeline.profile(pair.profile.bundleIdentifier, matches: installed.bundleID) {
                    method = .importedCertificate
                } else if accountStore.isSignedIn {
                    method = .appleID
                } else if importedStore.signingPair() != nil {
                    // Surfaces the profile-mismatch error with
                    // guidance instead of a sign-in demand.
                    method = .importedCertificate
                } else {
                    method = .appleID
                }
                try await pipeline.sign(
                    prepared: prepared,
                    method: method,
                    accountStore: accountStore,
                    importedStore: importedStore,
                    progress: { [weak self] text in
                        Task { @MainActor in
                            self?.statusText = text
                        }
                    }
                )
                try await pipeline.packageAndInstall(prepared: prepared) { [weak self] text, fraction in
                    Task { @MainActor in
                        self?.statusText = text
                        self?.progress = fraction
                    }
                }
                try RefreshRegistry.register(bundleID: installed.bundleID, name: prepared.name, method: method, originalIPA: local)
                completionMessage = "「\(installed.name)」をリフレッシュしました。次回からは通常のリフレッシュ対象になります。"
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Refreshes every app this store manages, one after another.
    /// Waits up to ~90 seconds for the device connection first:
    /// when invoked from the automation shortcut, the VPN tunnel
    /// may have only just been switched on. The connection probe
    /// itself also kicks the muxer, which speeds the tunnel up.
    func refreshAll(accountStore: AccountStore, importedStore: ImportedCertificateStore) async -> (succeeded: Int, failed: Int, total: Int) {
        let records = RefreshRegistry.records()
        guard !records.isEmpty else { return (0, 0, 0) }
        isWorking = true
        progress = 0
        defer { isWorking = false }

        if !DeviceLink.shared.isConnected {
            statusText = "デバイスへの接続を待っています…"
            var waited = 0
            while !DeviceLink.shared.isConnected && waited < 90 {
                // installedApps() blocks on FFI calls, so probe off
                // the main actor.
                let probe = Task.detached { try? DeviceLink.shared.installedApps() }
                _ = await probe.value
                if DeviceLink.shared.isConnected { break }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                waited += 5
            }
        }

        var succeeded = 0
        var failed = 0
        for (index, record) in records.enumerated() {
            statusText = "リフレッシュ中（\(index + 1)/\(records.count)）：\(record.name)"
            do {
                try await performRefresh(record: record, accountStore: accountStore, importedStore: importedStore)
                succeeded += 1
            } catch {
                failed += 1
            }
            progress = Double(index + 1) / Double(records.count)
        }
        statusText = nil
        return (succeeded, failed, records.count)
    }
}
