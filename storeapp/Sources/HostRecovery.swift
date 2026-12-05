//
//  HostRecovery.swift
//  StickContainer integrated store
//
//  Host-driven recovery (9.5.2): reinstall the host app
//  signed with the CURRENT developer certificate, invoked
//  from the host's own settings without launching the
//  StickStore guest UI.
//
//  Why this exists: the certificate-mismatch state (host
//  profile issued for a since-revoked install certificate,
//  current certificate valid but different) breaks both
//  JIT-less signing (F_ADDFILESIGS_RETURN EPERM) and the
//  StickStore guest launch (dies seconds after showing
//  its UI). The documented recovery — refresh / migrate
//  from inside StickStore — is circular when the store
//  itself will not stay up. The install machinery
//  (SigningPipeline, DeviceLink FFI, LdidSigner) lives
//  only in this framework, so the host dlopens
//  StoreApp.framework and calls the C entry point below
//  directly, bypassing the guest launch path entirely.
//  No duplicate classes are introduced: this code exists
//  exactly once, here.
//
//  The flow deliberately does NOT revoke or create
//  certificates. It reuses the stored current certificate
//  (preparing one only when none is usable, under the
//  same install-certificate protection as everywhere
//  else), downloads the newest StickContainer IPA from
//  the source, signs it under the on-device bundle ID and
//  installs it over the host. After it completes, the
//  host profile certificate and the JIT-less certificate
//  are the same certificate again.
//

import Combine
import Foundation

/// Progress callback for the host recovery entry point:
/// status text (UTF-8, may be nil) and fraction 0...1
/// (negative when indeterminate). Called on the main
/// thread. The string is strdup'ed; the host owns it and
/// must free() it after copying.
public typealias HostRecoveryProgressCallback = @convention(c) (UnsafePointer<CChar>?, Double) -> Void

/// Completion callback: nil on success, otherwise a
/// Japanese error message (UTF-8, strdup'ed; host frees).
/// Called once, on the main thread.
public typealias HostRecoveryCompletionCallback = @convention(c) (UnsafePointer<CChar>?) -> Void

@MainActor
enum HostRecovery {
    private static var activeCoordinator: InstallCoordinator?
    private static var cancellables: Set<AnyCancellable> = []

    static func reinstallHost(
        progress: HostRecoveryProgressCallback?,
        completion: HostRecoveryCompletionCallback?
    ) {
        guard activeCoordinator == nil else {
            completion?(strdup("復旧処理がすでに実行中です。"))
            return
        }
        let coordinator = InstallCoordinator()
        activeCoordinator = coordinator

        func report(_ text: String, _ fraction: Double = -1) {
            progress?(strdup(text), fraction)
        }
        // Forward the coordinator's published status (the
        // adoption-refresh flow reports through it) to the
        // host UI.
        coordinator.$statusText
            .compactMap { $0 }
            .sink { text in
                progress?(strdup(text), coordinator.progress)
            }
            .store(in: &cancellables)
        coordinator.$progress
            .sink { fraction in
                if let text = coordinator.statusText {
                    progress?(strdup(text), fraction)
                }
            }
            .store(in: &cancellables)

        Task { @MainActor in
            defer {
                cancellables.removeAll()
                activeCoordinator = nil
            }
            RefreshDiagnostics.begin("本体再インストール（本体設定から）")
            defer { RefreshDiagnostics.end() }
            do {
                try await run(coordinator: coordinator, report: report)
                completion?(nil)
            } catch {
                completion?(strdup(error.localizedDescription))
            }
        }
    }

    static func cancel() {
        activeCoordinator?.cancelCurrentOperation()
    }

    private static func run(
        coordinator: InstallCoordinator,
        report: (String, Double) -> Void
    ) async throws {
        let accountStore = AccountStore()
        let importedStore = ImportedCertificateStore()
        let sourceStore = SourceStore()

        guard accountStore.isSignedIn else {
            throw NSError(domain: "StickContainer", code: -50, userInfo: [NSLocalizedDescriptionKey: "Apple IDでサインインしていません。この画面でサインインしてから、もう一度お試しください。"])
        }
        guard let identity = InstallIdentity.current(),
              let hostBundleID = identity.hostBundleIdentifier else {
            throw NSError(domain: "StickContainer", code: -51, userInfo: [NSLocalizedDescriptionKey: "インストール情報を読み取れませんでした（プロファイルが見つかりません）。外部インストーラで本体を入れ直してください。"])
        }
        // The reinstall needs the device tunnel, and the
        // tunnel needs a pairing file. Check before doing
        // any signing work so the failure is immediate and
        // specific instead of a long wait.
        guard PairingStore.usablePairingFileURL() != nil else {
            throw NSError(domain: "StickContainer", code: -52, userInfo: [NSLocalizedDescriptionKey: "ペアリングファイルが見つからないため、デバイスに接続できません。StickStoreの設定「ペアリング」で作成するか、外部インストーラで本体を入れ直してください。"])
        }

        // Reuse the current certificate. prepareDeveloper-
        // Certificate never revokes the install certificate;
        // in the mismatch state the current certificate is
        // registered and is simply reused.
        report("現在の証明書を確認しています…", -1)
        RefreshDiagnostics.step("現在の証明書を確認")
        do {
            _ = try await accountStore.prepareDeveloperCertificate()
        } catch CertificatePreparationError.installCertificateOnly {
            throw NSError(domain: "StickContainer", code: -53, userInfo: [NSLocalizedDescriptionKey: "インストール証明書しか登録されていないため、現在の証明書では入れ直せません。StickStoreが開ける場合は設定の「移行する」を、開けない場合は外部インストーラで本体を入れ直してください。"])
        }

        report("デバイスへの接続を待っています…", -1)
        RefreshDiagnostics.step("デバイス接続待ち")
        coordinator.isWorking = true
        defer { coordinator.isWorking = false }
        let connected = await coordinator.waitForConnectionIfNeeded()
        guard connected else {
            throw NSError(domain: "StickContainer", code: -54, userInfo: [NSLocalizedDescriptionKey: coordinator.errorMessage ?? "デバイスに接続できませんでした。LocalDevVPNがオンになっているか確認してください。"])
        }

        report("最新版を確認しています…", -1)
        RefreshDiagnostics.step("ソース取得")
        await sourceStore.refresh()
        guard let sourceApp = sourceStore.sources.flatMap({ $0.apps }).first(where: {
            hostBundleID == $0.bundleIdentifier || hostBundleID.hasPrefix($0.bundleIdentifier + ".")
        }) else {
            throw NSError(domain: "StickContainer", code: -55, userInfo: [NSLocalizedDescriptionKey: "ソースにStickContainerが見つかりませんでした。ネットワーク接続を確認して、もう一度お試しください。"])
        }

        RefreshDiagnostics.step("本体アプリを確認")
        let installedApps = try await Task.detached(priority: .userInitiated) {
            try DeviceLink.shared.installedApps()
        }.value
        let installed = installedApps.first(where: { $0.bundleID == hostBundleID })
            ?? DeviceLink.InstalledAppInfo(
                bundleID: hostBundleID,
                name: "StickContainer",
                version: "",
                isDeveloperApp: true,
                isUserApp: true
            )

        let result = try await coordinator.performAdoptionRefresh(
            installed: installed,
            sourceApp: sourceApp,
            forcedMethod: .appleID,
            accountStore: accountStore,
            importedStore: importedStore
        )
        if result.finalBundleID != hostBundleID {
            throw NSError(domain: "StickContainer", code: -56, userInfo: [NSLocalizedDescriptionKey: "本体は現在のアカウント用ID（\(result.finalBundleID)）で別コピーとしてインストールされました。元の本体はそのまま残っています。インストール時と同じApple IDに切り替えて、もう一度お試しください。"])
        }
        report("完了しました", 1)
    }
}

/// C entry point the host calls after dlopen'ing
/// StoreApp.framework. See the file header for why.
@_cdecl("StickStoreReinstallHostWithCurrentCertificate")
public func stickStoreReinstallHostWithCurrentCertificate(
    _ progress: HostRecoveryProgressCallback?,
    _ completion: HostRecoveryCompletionCallback?
) {
    Task { @MainActor in
        HostRecovery.reinstallHost(progress: progress, completion: completion)
    }
}

/// Best-effort cancellation of a running host recovery
/// (waits and checkpoints stop early; a step already
/// inside the device library finishes on its own).
@_cdecl("StickStoreCancelHostRecovery")
public func stickStoreCancelHostRecovery() {
    Task { @MainActor in
        HostRecovery.cancel()
    }
}
