//
//  LCSelfUpdateView.swift
//  LiveContainerSwiftUI
//
//  AltContainerPlus 7.9.0: host self-update via minimuxer (the
//  SideStore approach). The builtin store cannot reliably install an
//  update over the running host (its self entry resolves through the
//  store database and failed at the install stage), so AltContainer
//  itself talks to the device's installation service through
//  minimuxer, using the pairing file it already holds and the
//  LocalDevVPN tunnel.
//
//  7.10.0: the full SideStore flow now lives here. The user signs in
//  with their Apple ID (GSA SRP + anisette, see LCAppleAuth), the
//  host registers the device / App IDs / app group, downloads fresh
//  provisioning profiles, signs the latest AltContainer IPA with the
//  profiles embedded (ZSign profile support), and installs it over
//  itself through minimuxer. The signing certificate is shared with
//  the builtin store through the keychain, and the Apple ID session
//  (never the password) is kept so later updates can skip sign-in.
//  The manual path from 7.9.0 (install an already-signed IPA, or
//  download the unsigned IPA) remains below.
//

import Compression
import SwiftUI
import UniformTypeIdentifiers

private enum MinimuxerBridge {
    private static var started = false

    static func pairingString() -> String? {
        guard let url = LCPairingFileSync.storedPairingFile(),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        // minimuxer parses the pairing file as a plist string;
        // normalize through PropertyListSerialization so a binary
        // plist on disk is handed over as XML.
        if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
           let xml = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
           let string = String(data: xml, encoding: .utf8) {
            return string
        }
        return String(data: data, encoding: .utf8)
    }

    static func ensureStarted() throws {
        if started && ready() {
            return
        }
        guard let pairing = pairingString() else {
            throw MinimuxerError.PairingFile
        }
        target_minimuxer_address()
        let logPath = NSTemporaryDirectory() + "minimuxer.log"
        try start(pairing, logPath)
        started = true
    }

    static func describe(_ error: Error) -> String {
        if let minimuxerError = error as? MinimuxerError {
            return describe_error(minimuxerError).toString()
        }
        return error.localizedDescription
    }
}

/// Reads the bundle identifier of the .app inside an IPA (zip) by
/// locating Payload/*.app/Info.plist in the central directory and
/// extracting just that entry. Returns nil when parsing fails.
private func ipaBundleIdentifier(_ data: Data) -> String? {
    func u16(_ offset: Int) -> Int {
        Int(data[offset]) | (Int(data[offset + 1]) << 8)
    }
    func u32(_ offset: Int) -> Int {
        Int(data[offset]) | (Int(data[offset + 1]) << 8) | (Int(data[offset + 2]) << 16) | (Int(data[offset + 3]) << 24)
    }
    // End of central directory record (search the tail, incl. comment).
    var eocd = -1
    let scanStart = max(0, data.count - 65557)
    var i = data.count - 22
    while i >= scanStart {
        if u32(i) == 0x06054b50 {
            eocd = i
            break
        }
        i -= 1
    }
    guard eocd >= 0 else { return nil }
    let entryCount = u16(eocd + 10)
    var offset = u32(eocd + 16)
    var infoPlist: (localHeader: Int, method: Int, compressedSize: Int)? = nil
    for _ in 0..<entryCount {
        guard offset + 46 <= data.count, u32(offset) == 0x02014b50 else { return nil }
        let method = u16(offset + 10)
        let compressedSize = u32(offset + 20)
        let nameLength = u16(offset + 28)
        let extraLength = u16(offset + 30)
        let commentLength = u16(offset + 32)
        let localHeader = u32(offset + 42)
        let nameData = data.subdata(in: (offset + 46)..<(offset + 46 + nameLength))
        let name = String(data: nameData, encoding: .utf8) ?? ""
        if name.hasPrefix("Payload/") && name.hasSuffix(".app/Info.plist")
            && name.components(separatedBy: "/").count == 3 {
            infoPlist = (localHeader, method, compressedSize)
            break
        }
        offset += 46 + nameLength + extraLength + commentLength
    }
    guard let entry = infoPlist else { return nil }
    let lh = entry.localHeader
    guard lh + 30 <= data.count, u32(lh) == 0x04034b50 else { return nil }
    let dataStart = lh + 30 + u16(lh + 26) + u16(lh + 28)
    guard dataStart + entry.compressedSize <= data.count else { return nil }
    let raw = data.subdata(in: dataStart..<(dataStart + entry.compressedSize))
    let plistData: Data?
    if entry.method == 0 {
        plistData = raw
    } else if entry.method == 8 {
        // Info.plist entries are small; cap the inflated size.
        let capacity = 1 << 20
        var inflated = Data(count: capacity)
        let written = inflated.withUnsafeMutableBytes { dst -> Int in
            raw.withUnsafeBytes { src -> Int in
                guard let dstPtr = dst.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let srcPtr = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return 0
                }
                return compression_decode_buffer(dstPtr, capacity, srcPtr, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        plistData = written > 0 ? inflated.prefix(written) : nil
    } else {
        plistData = nil
    }
    guard let plistData,
          let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
          let dict = plist as? [String: Any] else {
        return nil
    }
    return dict["CFBundleIdentifier"] as? String
}

struct LCSelfUpdateView: View {
    @State private var pairingOK: Bool?
    @State private var connectionOK: Bool?
    @State private var deviceUDID: String?
    @State private var logLines: [String] = []
    @State private var busy = false
    @State private var showImporter = false
    // 7.10.0 automatic (SideStore-style) update state.
    @State private var appleIDInput = ""
    @State private var passwordInput = ""
    @State private var signedInEmail: String?
    @State private var awaitingTwoFactor = false
    @State private var twoFactorCode = ""
    @State private var pendingTwoFactorSubmit: ((String?) -> Void)?

    private static let sourceURL = URL(string: "https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/apps_altcontainerplus.json")!

    var body: some View {
        Form {
            Section {
                Text("lc.selfUpdate.intro".loc)
                    .font(.callout)
            }
            Section {
                statusRow("lc.selfUpdate.pairing".loc, state: pairingOK)
                statusRow("lc.selfUpdate.connection".loc, state: connectionOK)
                if let deviceUDID {
                    HStack {
                        Text("UDID")
                        Spacer()
                        Text(deviceUDID)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Button {
                    checkPrerequisites()
                } label: {
                    Text("lc.selfUpdate.recheck".loc)
                }
                .disabled(busy)
            } header: {
                Text("lc.selfUpdate.prereq".loc)
            }
            Section {
                if awaitingTwoFactor {
                    Text("lc.selfUpdate.twoFactorPrompt".loc)
                        .font(.callout)
                    TextField("lc.selfUpdate.twoFactorCode".loc, text: $twoFactorCode)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                    Button {
                        submitTwoFactorCode()
                    } label: {
                        Text("lc.selfUpdate.twoFactorSubmit".loc)
                    }
                    .disabled(twoFactorCode.isEmpty)
                } else if let signedInEmail {
                    HStack {
                        Text("lc.selfUpdate.appleID".loc)
                        Spacer()
                        Text(signedInEmail)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Button {
                        updateNow()
                    } label: {
                        Text("lc.selfUpdate.updateNow".loc)
                    }
                    .disabled(busy)
                    Button(role: .destructive) {
                        signOut()
                    } label: {
                        Text("lc.selfUpdate.signOut".loc)
                    }
                    .disabled(busy)
                } else {
                    TextField("lc.selfUpdate.appleID".loc, text: $appleIDInput)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField("lc.selfUpdate.password".loc, text: $passwordInput)
                        .textContentType(.password)
                    Button {
                        signInAndUpdate()
                    } label: {
                        Text("lc.selfUpdate.signInAndUpdate".loc)
                    }
                    .disabled(busy || appleIDInput.isEmpty || passwordInput.isEmpty)
                }
            } header: {
                Text("lc.selfUpdate.autoTitle".loc)
            } footer: {
                Text("lc.selfUpdate.autoNote".loc)
            }
            Section {
                Button {
                    showImporter = true
                } label: {
                    Text("lc.selfUpdate.pickSigned".loc)
                }
                .disabled(busy)
                Button {
                    downloadLatest()
                } label: {
                    Text("lc.selfUpdate.downloadLatest".loc)
                }
                .disabled(busy)
            } header: {
                Text("lc.selfUpdate.install".loc)
            } footer: {
                Text("lc.selfUpdate.signingNote".loc)
            }
            if !logLines.isEmpty {
                Section {
                    ScrollView {
                        Text(logLines.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 260)
                } header: {
                    Text("lc.selfUpdate.log".loc)
                }
            }
        }
        .navigationTitle("lc.selfUpdate.title".loc)
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .item],
                      allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                installPickedIPA(url)
            }
        }
        .onAppear {
            if signedInEmail == nil {
                signedInEmail = LCSelfUpdateStore.loadSession()?.appleID
            }
            checkPrerequisites()
        }
    }

    private func statusRow(_ title: String, state: Bool?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let state {
                Image(systemName: state ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(state ? .green : .red)
            } else {
                ProgressView()
            }
        }
    }

    private func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.timeStyle = .medium
        logLines.append("[\(formatter.string(from: Date()))] \(message)")
    }

    private func checkPrerequisites() {
        LCPairingFileSync.importFromGuests()
        pairingOK = LCPairingFileSync.storedPairingFile() != nil
        guard pairingOK == true else {
            connectionOK = false
            return
        }
        connectionOK = nil
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            var connected = false
            var udid: String? = nil
            do {
                try MinimuxerBridge.ensureStarted()
                connected = test_device_connection()
                udid = fetch_udid()?.toString()
            } catch {
                connected = false
            }
            DispatchQueue.main.async {
                connectionOK = connected
                deviceUDID = udid
                busy = false
            }
        }
    }

    private func installPickedIPA(_ url: URL) {
        busy = true
        appendLog("lc.selfUpdate.logReading".loc)
        DispatchQueue.global(qos: .userInitiated).async {
            func fail(_ message: String) {
                DispatchQueue.main.async {
                    appendLog(message)
                    busy = false
                }
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                fail("lc.selfUpdate.logReadFailed".loc)
                return
            }
            let bundleID = ipaBundleIdentifier(data) ?? Bundle.main.bundleIdentifier ?? ""
            DispatchQueue.main.async {
                appendLog("lc.selfUpdate.logTarget".localizeWithFormat(bundleID, ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)))
            }
            do {
                try MinimuxerBridge.ensureStarted()
            } catch {
                fail("lc.selfUpdate.logStartFailed".loc + ": " + MinimuxerBridge.describe(error))
                return
            }
            do {
                DispatchQueue.main.async { appendLog("lc.selfUpdate.logUploading".loc) }
                try data.withUnsafeBytes { buffer in
                    try yeet_app_afc(bundleID, buffer.bindMemory(to: UInt8.self))
                }
                if bundleID == Bundle.main.bundleIdentifier {
                    DispatchQueue.main.async { appendLog("lc.selfUpdate.logSelfWarning".loc) }
                }
                DispatchQueue.main.async { appendLog("lc.selfUpdate.logInstalling".loc) }
                try install_ipa(bundleID)
                DispatchQueue.main.async {
                    appendLog("lc.selfUpdate.logDone".loc)
                    busy = false
                }
            } catch {
                fail("lc.selfUpdate.logInstallFailed".loc + ": " + MinimuxerBridge.describe(error))
            }
        }
    }

    /// Downloads the newest AltContainer IPA from the app source and
    /// stores it under Documents/SelfUpdate. Shared by the manual
    /// download button and the automatic update flow.
    private func fetchLatestIPAFile() async throws -> (file: URL, version: String) {
        let (sourceData, _) = try await URLSession.shared.data(from: Self.sourceURL)
        guard let root = try JSONSerialization.jsonObject(with: sourceData) as? [String: Any],
              let apps = root["apps"] as? [[String: Any]],
              let app = apps.first,
              let versions = app["versions"] as? [[String: Any]],
              let latest = versions.first,
              let version = latest["version"] as? String,
              let downloadURLString = latest["downloadURL"] as? String,
              let downloadURL = URL(string: downloadURLString) else {
            throw NSError(domain: "LCSelfUpdate", code: 1, userInfo: [NSLocalizedDescriptionKey: "lc.selfUpdate.logSourceParseFailed".loc])
        }
        appendLog("lc.selfUpdate.logDownloading".localizeWithFormat(version))
        let (ipaData, _) = try await URLSession.shared.data(from: downloadURL)
        let dir = LCPath.docPath.appendingPathComponent("SelfUpdate", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("AltContainer-\(version).ipa")
        try ipaData.write(to: file, options: .atomic)
        return (file, version)
    }

    private func downloadLatest() {
        busy = true
        appendLog("lc.selfUpdate.logFetchingSource".loc)
        Task {
            defer { busy = false }
            do {
                let (file, _) = try await fetchLatestIPAFile()
                appendLog("lc.selfUpdate.logDownloaded".localizeWithFormat(file.lastPathComponent))
                appendLog("lc.selfUpdate.logUnsignedNote".loc)
            } catch {
                appendLog("lc.selfUpdate.logDownloadFailed".loc + ": " + error.localizedDescription)
            }
        }
    }

    // MARK: - Automatic update (7.10.0, SideStore-style)

    private func submitTwoFactorCode() {
        let submit = pendingTwoFactorSubmit
        pendingTwoFactorSubmit = nil
        awaitingTwoFactor = false
        let code = twoFactorCode
        twoFactorCode = ""
        submit?(code)
    }

    private func signOut() {
        LCSelfUpdateStore.clearSession()
        signedInEmail = nil
        appendLog("lc.selfUpdate.logSignedOut".loc)
    }

    private func signInAndUpdate() {
        busy = true
        let appleID = appleIDInput
        let password = passwordInput
        Task {
            defer { busy = false }
            do {
                appendLog("lc.selfUpdate.logSigningIn".loc)
                let session = try await authenticate(appleID: appleID, password: password)
                LCSelfUpdateStore.save(session)
                signedInEmail = session.appleID
                passwordInput = ""
                appendLog("lc.selfUpdate.logSignedIn".localizeWithFormat(session.appleID))
                try await performAutomaticUpdate(session: session)
            } catch {
                appendLog("lc.selfUpdate.logAutoFailed".loc + ": " + error.localizedDescription)
            }
        }
    }

    private func updateNow() {
        guard let session = LCSelfUpdateStore.loadSession() else {
            signedInEmail = nil
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await performAutomaticUpdate(session: session)
            } catch {
                appendLog("lc.selfUpdate.logAutoFailed".loc + ": " + error.localizedDescription)
                appendLog("lc.selfUpdate.logSessionHint".loc)
            }
        }
    }

    private func authenticate(appleID: String, password: String) async throws -> LCAppleSession {
        try await withCheckedThrowingContinuation { continuation in
            LCAppleAuth.authenticate(withAppleID: appleID, password: password, verificationHandler: { submit in
                DispatchQueue.main.async {
                    pendingTwoFactorSubmit = submit
                    awaitingTwoFactor = true
                    appendLog("lc.selfUpdate.logTwoFactor".loc)
                }
            }, completion: { session, error in
                DispatchQueue.main.async {
                    awaitingTwoFactor = false
                    pendingTwoFactorSubmit = nil
                }
                if let session {
                    continuation.resume(returning: session)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: LCAppleAPIErrorDomain, code: 0, userInfo: [NSLocalizedDescriptionKey: "Unknown error"]))
                }
            })
        }
    }

    /// Bridges an ObjC completion-handler API into async/await.
    private func awaitCall<T>(_ body: (@escaping (T?, Error?) -> Void) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            body { value, error in
                if let value {
                    continuation.resume(returning: value)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: LCAppleAPIErrorDomain, code: 0, userInfo: [NSLocalizedDescriptionKey: "Unknown error"]))
                }
            }
        }
    }

    private func performAutomaticUpdate(session: LCAppleSession) async throws {
        let api = LCAppleDeveloperAPI(session: session)

        appendLog("lc.selfUpdate.logFetchingTeams".loc)
        let teams: [LCATeam] = try await awaitCall { done in
            api.fetchTeams { value, error in done(value, error) }
        }
        guard let team = teams.first(where: { $0.isFreeTeam }) ?? teams.first else {
            throw NSError(domain: LCAppleAPIErrorDomain, code: Int(LCAppleAPIError.noTeams.rawValue), userInfo: [NSLocalizedDescriptionKey: "No developer teams are available for this Apple ID."])
        }
        appendLog("lc.selfUpdate.logTeam".localizeWithFormat(team.name, team.identifier))

        // The install half still needs the pairing file + tunnel.
        appendLog("lc.selfUpdate.logConnecting".loc)
        try MinimuxerBridge.ensureStarted()
        guard let udid = fetch_udid()?.toString(), !udid.isEmpty else {
            throw NSError(domain: "LCSelfUpdate", code: 2, userInfo: [NSLocalizedDescriptionKey: "lc.selfUpdate.logNoUDID".loc])
        }

        let devices: [LCADevice] = try await awaitCall { done in
            api.fetchDevices(for: team) { value, error in done(value, error) }
        }
        if devices.contains(where: { $0.identifier == udid }) {
            appendLog("lc.selfUpdate.logDeviceKnown".loc)
        } else {
            appendLog("lc.selfUpdate.logRegisteringDevice".loc)
            do {
                let _: LCADevice = try await awaitCall { done in
                    api.registerDevice(withName: UIDevice.current.name, udid: udid, team: team) { value, error in done(value, error) }
                }
            } catch let error as NSError {
                if error.domain != LCAppleAPIErrorDomain || error.code != Int(LCAppleAPIError.deviceAlreadyRegistered.rawValue) {
                    throw error
                }
            }
            appendLog("lc.selfUpdate.logDeviceRegistered".loc)
        }

        let (certificate, certificatePassword) = try await ensureCertificate(api: api, team: team)

        appendLog("lc.selfUpdate.logFetchingSource".loc)
        let (ipaFile, _) = try await fetchLatestIPAFile()

        // Unpack into a scratch folder.
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("SelfUpdateWork-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }
        appendLog("lc.selfUpdate.logExtracting".loc)
        guard extract(ipaFile.path, workDir.path, Progress()) == 0 else {
            throw NSError(domain: "LCSelfUpdate", code: 3, userInfo: [NSLocalizedDescriptionKey: "lc.selfUpdate.logExtractFailed".loc])
        }
        let payloadDir = workDir.appendingPathComponent("Payload", isDirectory: true)
        guard let appName = try fm.contentsOfDirectory(atPath: payloadDir.path).first(where: { $0.hasSuffix(".app") }) else {
            throw NSError(domain: "LCSelfUpdate", code: 4, userInfo: [NSLocalizedDescriptionKey: "lc.selfUpdate.logExtractFailed".loc])
        }
        let appURL = payloadDir.appendingPathComponent(appName, isDirectory: true)

        // Work out the bundle IDs the new build must carry: the
        // running host's own IDs, so installd treats this as an
        // update of the installed app (extensions included).
        let targets = try bundleTargets(appURL: appURL)
        appendLog("lc.selfUpdate.logTargets".localizeWithFormat(String(targets.count)))

        // Register (or reuse) one App ID per bundle.
        let existingAppIDs: [LCAAppID] = try await awaitCall { done in
            api.fetchAppIDs(for: team) { value, error in done(value, error) }
        }
        var appIDs: [String: LCAAppID] = [:] // relative bundle path -> App ID
        for target in targets {
            if let existing = existingAppIDs.first(where: { $0.bundleIdentifier == target.bundleID }) {
                appIDs[target.relativePath] = existing
            } else {
                appendLog("lc.selfUpdate.logRegisteringAppID".localizeWithFormat(target.bundleID))
                let created: LCAAppID = try await awaitCall { done in
                    api.addAppID(withName: target.appIDName, bundleIdentifier: target.bundleID, team: team) { value, error in done(value, error) }
                }
                appIDs[target.relativePath] = created
            }
        }

        // App group: the running host's group must be on every App ID
        // before profiles are fetched, or the profiles will not carry
        // the application-groups entitlement.
        if let groupID = LCSharedUtils.appGroupID(), !groupID.isEmpty, groupID != "Unknown" {
            let groups: [LCAAppGroup] = try await awaitCall { done in
                api.fetchAppGroups(for: team) { value, error in done(value, error) }
            }
            let group: LCAAppGroup
            if let existing = groups.first(where: { $0.groupIdentifier == groupID }) {
                group = existing
            } else {
                appendLog("lc.selfUpdate.logCreatingGroup".localizeWithFormat(groupID))
                group = try await awaitCall { done in
                    api.addAppGroup(withName: "AltContainer", groupIdentifier: groupID, team: team) { value, error in done(value, error) }
                }
            }
            for target in targets {
                guard let appID = appIDs[target.relativePath] else { continue }
                let _: Bool = try await awaitCall { completion in
                    api.assignAppID(appID, toAppGroup: group, team: team) { success, error in
                        completion(success ? true : nil, error)
                    }
                }
            }
            appendLog("lc.selfUpdate.logGroupAssigned".loc)
        } else {
            appendLog("lc.selfUpdate.logNoGroup".loc)
        }

        // Fetch a fresh profile per bundle.
        var profiles: [String: Data] = [:]
        for target in targets {
            guard let appID = appIDs[target.relativePath] else { continue }
            appendLog("lc.selfUpdate.logFetchingProfile".localizeWithFormat(target.bundleID))
            let profile: Data = try await awaitCall { done in
                api.fetchProvisioningProfile(for: appID, team: team) { data, error in
                    done(data as Data?, error)
                }
            }
            profiles[target.relativePath] = profile
        }

        // Rewrite the bundle IDs inside the downloaded app.
        for target in targets {
            try rewriteBundleIdentifier(in: target.bundleURL, to: target.bundleID)
        }

        // Sign with the profiles embedded.
        appendLog("lc.selfUpdate.logSigning".loc)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            LCUtils.signAppBundle(forSelfUpdate: appURL, certData: certificate, password: certificatePassword, profiles: profiles) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "LCSelfUpdate", code: 5, userInfo: [NSLocalizedDescriptionKey: "Signing failed"]))
                }
            }
        }

        // Repackage and install over the running host.
        appendLog("lc.selfUpdate.logPackaging".loc)
        guard let zipData = LCUtils.zipData(forFolder: workDir) else {
            throw NSError(domain: "LCSelfUpdate", code: 6, userInfo: [NSLocalizedDescriptionKey: "lc.selfUpdate.logPackageFailed".loc])
        }
        let runtimeBundleID = Bundle.main.bundleIdentifier ?? targets[0].bundleID
        appendLog("lc.selfUpdate.logUploading".loc)
        try zipData.withUnsafeBytes { buffer in
            try yeet_app_afc(runtimeBundleID, buffer.bindMemory(to: UInt8.self))
        }
        appendLog("lc.selfUpdate.logSelfWarning".loc)
        appendLog("lc.selfUpdate.logInstalling".loc)
        try install_ipa(runtimeBundleID)
        appendLog("lc.selfUpdate.logDone".loc)
    }

    /// Reuses the shared keychain certificate when it belongs to the
    /// selected team; otherwise creates a new development certificate
    /// (CSR on-device, exchanged through the developer API) and stores
    /// it in the shared keychain for the builtin store / JIT-less
    /// importer to reuse.
    private func ensureCertificate(api: LCAppleDeveloperAPI, team: LCATeam) async throws -> (certificate: Data, password: String) {
        if let existing = LCSelfUpdateStore.sharedSigningCertificate() {
            var candidates = [""]
            if let machineID = LCSelfUpdateStore.sharedSigningCertificateMachineID(), !machineID.isEmpty {
                candidates.append(machineID)
            }
            if let importedPassword = LCSharedUtils.certificatePassword(), !importedPassword.isEmpty, !candidates.contains(importedPassword) {
                candidates.append(importedPassword)
            }
            for candidate in candidates {
                if let teamID = LCUtils.getCertTeamId(withKeyData: existing as Data, password: candidate), teamID == team.identifier {
                    appendLog("lc.selfUpdate.logReusingCertificate".loc)
                    return (existing as Data, candidate)
                }
            }
        }
        appendLog("lc.selfUpdate.logCreatingCertificate".loc)
        var csr: NSString?
        var privateKey: NSString?
        guard LCUtils.generateSelfUpdateCSR(&csr, privateKeyPEM: &privateKey), let csr, let privateKey else {
            throw NSError(domain: "LCSelfUpdate", code: 7, userInfo: [NSLocalizedDescriptionKey: "lc.selfUpdate.logCSRFailed".loc])
        }
        let machineID = UUID().uuidString
        let certificateData: Data = try await awaitCall { done in
            api.submitCertificateRequest(csr as String, machineName: "AltContainer", machineID: machineID, team: team) { data, error in
                done(data as Data?, error)
            }
        }
        guard let p12 = LCUtils.selfUpdateP12(withCertificateData: certificateData, privateKeyPEM: privateKey as String) else {
            throw NSError(domain: "LCSelfUpdate", code: 8, userInfo: [NSLocalizedDescriptionKey: "lc.selfUpdate.logP12Failed".loc])
        }
        LCSelfUpdateStore.saveSharedSigningCertificate(p12, machineID: machineID)
        appendLog("lc.selfUpdate.logCertificateSaved".loc)
        return (p12, "")
    }

    private struct BundleTarget {
        var relativePath: String // "" for the main app
        var bundleURL: URL
        var bundleID: String
        var appIDName: String
    }

    /// Maps every bundle in the downloaded app (main + .appex) to the
    /// bundle ID it must be signed as: the running host's ID for the
    /// same bundle when known, otherwise the downloaded ID with the
    /// running host's team suffix applied.
    private func bundleTargets(appURL: URL) throws -> [BundleTarget] {
        let fm = FileManager.default
        func bundleID(of url: URL) -> String? {
            guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) else { return nil }
            return info["CFBundleIdentifier"] as? String
        }
        func displayName(of url: URL, fallback: String) -> String {
            let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist"))
            let raw = (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String) ?? fallback
            var sanitized = ""
            sanitized.unicodeScalars.append(contentsOf: raw.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " })
            let collapsed = sanitized.split(separator: " ").joined(separator: " ")
            return collapsed.isEmpty ? "AltContainer" : collapsed
        }
        guard let runtimeMainID = Bundle.main.bundleIdentifier,
              let releaseMainID = bundleID(of: appURL) else {
            throw NSError(domain: "LCSelfUpdate", code: 9, userInfo: [NSLocalizedDescriptionKey: "lc.selfUpdate.logExtractFailed".loc])
        }
        var runtimeAppexIDs: [String: String] = [:]
        let runtimePlugIns = Bundle.main.bundleURL.appendingPathComponent("PlugIns", isDirectory: true)
        for name in (try? fm.contentsOfDirectory(atPath: runtimePlugIns.path)) ?? [] where name.hasSuffix(".appex") {
            if let id = bundleID(of: runtimePlugIns.appendingPathComponent(name)) {
                runtimeAppexIDs[name] = id
            }
        }
        var targets = [BundleTarget(relativePath: "", bundleURL: appURL, bundleID: runtimeMainID, appIDName: displayName(of: appURL, fallback: "AltContainer"))]
        let plugIns = appURL.appendingPathComponent("PlugIns", isDirectory: true)
        for name in (try? fm.contentsOfDirectory(atPath: plugIns.path)) ?? [] where name.hasSuffix(".appex") {
            let appexURL = plugIns.appendingPathComponent(name, isDirectory: true)
            guard let downloadedID = bundleID(of: appexURL) else { continue }
            let targetID: String
            if let runtimeID = runtimeAppexIDs[name] {
                targetID = runtimeID
            } else if runtimeMainID.hasPrefix(releaseMainID), downloadedID.hasPrefix(releaseMainID) {
                targetID = runtimeMainID + String(downloadedID.dropFirst(releaseMainID.count))
            } else {
                targetID = downloadedID
            }
            targets.append(BundleTarget(relativePath: "PlugIns/\(name)", bundleURL: appexURL, bundleID: targetID, appIDName: displayName(of: appexURL, fallback: String(name.dropLast(6)))))
        }
        return targets
    }

    private func rewriteBundleIdentifier(in bundleURL: URL, to newID: String) throws {
        let infoURL = bundleURL.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: infoURL)
        var format = PropertyListSerialization.PropertyListFormat.xml
        let plist = try PropertyListSerialization.propertyList(from: data, format: &format)
        guard var dict = plist as? [String: Any] else { return }
        dict["CFBundleIdentifier"] = newID
        let out = try PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0)
        try out.write(to: infoURL, options: .atomic)
    }
}
