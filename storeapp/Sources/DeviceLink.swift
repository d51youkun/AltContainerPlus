//
//  DeviceLink.swift
//  AltContainer integrated store
//
//  Talks to the device itself through StikDebug's idevice Rust FFI:
//  a RemotePairing (RSD) tunnel over the LocalDevVPN address, then
//  lockdownd / installation_proxy / AFC / debugserver on top of it.
//  No AltServer protocol is involved anywhere.
//
//  The tunnel + JIT sequences mirror StikDebug's JITEnableContext:
//   - tunnel_create_rppairing(sockaddr, hostname, pairing file)
//     -> (adapter, handshake)
//   - JIT: fresh tunnel -> remote_server + debug_proxy ->
//     process_control launches the app suspended -> debugserver
//     QStartNoAckMode -> vAttach;<pid> -> D (detach).
//

import Foundation
import Network

enum DeviceError: LocalizedError {
    case ffi(code: Int, message: String)
    case notConnected
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .ffi(_, let message):
            return message
        case .notConnected:
            return "デバイスに接続されていません。"
        case .invalidResponse(let detail):
            return "デバイスから不正な応答が返りました（\(detail)）"
        }
    }
}

// MARK: - Remote pairing port resolution (Bonjour, fallback 49152)

enum RemotePairingPortResolver {
    static let fallback: UInt16 = 49152

    enum Source {
        case manual
        case cached
        case bonjour
        case fallback
    }

    struct Resolution {
        let port: UInt16
        let source: Source
    }

    static func resolve(targetIPAddress: String, timeout: TimeInterval = 4) -> UInt16 {
        resolveDetailed(targetIPAddress: targetIPAddress, timeout: timeout).port
    }

    /// Resolution order (9.5.4): manual override, then the
    /// port Bonjour resolved last time (shared with the
    /// host), then a fresh Bonjour browse, then the fixed
    /// fallback. The cached step matters for the host-side
    /// recovery: on device (9.5.3) both recovery entries
    /// exited during the connection wait, which is the
    /// first time this machinery — Bonjour browse included
    /// — ran from the host process instead of the store
    /// guest. Reusing the guest-resolved port keeps the
    /// host path to a plain TCP/FFI connect. A failed
    /// tunnel attempt with a cached port clears the cache
    /// and retries with discovery (see DeviceLink.connect).
    static func resolveDetailed(
        targetIPAddress: String,
        timeout: TimeInterval = 4,
        allowCached: Bool = true
    ) -> Resolution {
        let override = SettingsStore.remotePairingPortOverride
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !override.isEmpty, let port = UInt16(override), port != 0 {
            return Resolution(port: port, source: .manual)
        }
        if allowCached, let cached = SettingsStore.cachedRemotePairingPort {
            return Resolution(port: cached, source: .cached)
        }
        RefreshDiagnostics.step("RemotePairingポート探索（Bonjour）")
        let worker = DiscoveryWorker()
        if let discovered = worker.discover(timeout: timeout) {
            SettingsStore.cachedRemotePairingPort = discovered
            return Resolution(port: discovered, source: .bonjour)
        }
        return Resolution(port: fallback, source: .fallback)
    }

    private final class DiscoveryWorker {
        private let queue = DispatchQueue(label: "com.altcontainer.store.portDiscovery")
        private let semaphore = DispatchSemaphore(value: 0)
        private var browser: NWBrowser?
        private var connection: NWConnection?
        private var resolvedPort: UInt16?
        private var finished = false

        func discover(timeout: TimeInterval) -> UInt16? {
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            let browser = NWBrowser(for: .bonjour(type: "_remotepairing._tcp", domain: "local."), using: parameters)
            self.browser = browser
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                guard let self, !self.finished else { return }
                for result in results {
                    guard case .service = result.endpoint, self.connection == nil else { continue }
                    let connection = NWConnection(to: result.endpoint, using: parameters)
                    self.connection = connection
                    connection.stateUpdateHandler = { [weak self, weak connection] state in
                        guard let self, let connection else { return }
                        switch state {
                        case .ready, .waiting:
                            if case .hostPort(_, let port) = connection.currentPath?.remoteEndpoint, port.rawValue != 0 {
                                self.resolvedPort = port.rawValue
                                self.finish()
                            }
                        case .failed, .cancelled:
                            self.finish()
                        default:
                            break
                        }
                    }
                    connection.start(queue: self.queue)
                }
            }
            browser.stateUpdateHandler = { [weak self] state in
                switch state {
                case .failed, .cancelled:
                    self?.finish()
                default:
                    break
                }
            }
            browser.start(queue: queue)
            _ = semaphore.wait(timeout: .now() + timeout)
            queue.sync { finish() }
            return resolvedPort
        }

        private func finish() {
            guard !finished else { return }
            finished = true
            browser?.cancel()
            connection?.cancel()
            semaphore.signal()
        }
    }
}

// MARK: - Device link

final class DeviceLink {
    static let shared = DeviceLink()

    private let lock = NSLock()
    /// Serializes whole device operations (9.4.9). withHandles
    /// used to copy the handles under `lock` and then run the
    /// FFI body unlocked, so a concurrent disconnect() could
    /// free adapter/handshake mid-operation and two operations
    /// could drive the same tunnel at once — prime suspect for
    /// the StickStore launch crash, where MyApps load, inbox
    /// handling and the connection probe all start together.
    /// Recursive so a nested call on the same thread cannot
    /// self-deadlock; cross-thread use still serializes.
    private let operationLock = NSRecursiveLock()
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?
    /// Set when disconnect() is requested while an operation
    /// is in flight (9.5.0): the teardown is deferred until
    /// the operation finishes, and a connect() that wins the
    /// race in between tears the old tunnel down first instead
    /// of silently reusing a tunnel the user asked to drop.
    private var disconnectPending = false

    var isConnected: Bool {
        lock.lock()
        defer { lock.unlock() }
        return adapter != nil && handshake != nil && !disconnectPending
    }

    // MARK: Error helper

    static func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ context: String) throws {
        guard let error else { return }
        let code = Int(error.pointee.code)
        // String(validatingUTF8:) instead of String(cString:)
        // (9.5.5): a non-UTF8 or truncated message from the
        // Rust side must degrade to the context text, not
        // trap while we are already handling an error.
        let detail = error.pointee.message.flatMap { String(validatingUTF8: $0) } ?? context
        idevice_error_free(error)
        throw DeviceError.ffi(code: code, message: detail == context ? context : "\(context): \(detail)")
    }

    /// Initializes the idevice Rust logger once per process
    /// (9.5.5). StikDebug always does this in
    /// JITEnableContext.init; we never did. On device the
    /// process exits right after 「トンネル接続完了」 —
    /// inside the first RSD service connection — with no
    /// error UI, which is what a Rust panic/abort across
    /// the FFI looks like. With the logger writing to a
    /// file in the shared store Library, the panic reason
    /// survives the crash and can be read on the next
    /// launch from either side. Info level, matching
    /// StikDebug (Debug would include pairing credentials
    /// and protocol payloads).
    private static let loggerOnce: Void = {
        let dir = SharedAccountStorage.storeHome
            .appendingPathComponent("Library", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let logURL = dir.appendingPathComponent("idevice_log.txt")
        // Rotate a bloated log before the library appends
        // to it forever.
        if let size = (try? FileManager.default.attributesOfItem(atPath: logURL.path))?[.size] as? NSNumber,
           size.intValue > 1_048_576 {
            try? FileManager.default.removeItem(at: logURL)
        }
        var path = Array(logURL.path.utf8CString)
        path.withUnsafeMutableBufferPointer { buffer in
            _ = idevice_init_logger(Info, Info, buffer.baseAddress)
        }
    }()

    static func ensureLoggerInitialized() {
        _ = loggerOnce
    }

    // MARK: Tunnel lifecycle

    private struct TunnelHandles {
        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        mutating func free() {
            if let handshake { rsd_handshake_free(handshake); self.handshake = nil }
            if let adapter { adapter_free(adapter); self.adapter = nil }
        }
    }

    private func createTunnel(hostname: String, resolution: RemotePairingPortResolver.Resolution? = nil) throws -> TunnelHandles {
        Self.ensureLoggerInitialized()
        // Only a file the RPPairing parser accepts can build the
        // tunnel; a lockdown-format record found by the loose
        // search would fail here with an opaque FFI error.
        let pairingURL = try PairingStore.requireUsablePairingFileURL()
        var pairingFile: OpaquePointer?
        try Self.check(
            pairingURL.path.withCString { rp_pairing_file_read($0, &pairingFile) },
            "ペアリングファイルの読み込みに失敗しました"
        )
        defer { rp_pairing_file_free(pairingFile) }
        guard let pairingFile else {
            throw DeviceError.invalidResponse("ペアリングファイル")
        }

        let targetIP = SettingsStore.targetIP
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        let parsed = targetIP.withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }
        guard parsed == 1 else {
            throw DeviceError.invalidResponse("接続先IPアドレスが不正です")
        }
        let resolved = resolution ?? RemotePairingPortResolver.resolveDetailed(targetIPAddress: targetIP)
        addr.sin_port = resolved.port.bigEndian
        RefreshDiagnostics.step("トンネル接続先ポート確定（\(resolved.port)）")

        var storage = sockaddr_storage()
        withUnsafeMutableBytes(of: &storage) { dest in
            withUnsafeBytes(of: &addr) { src in
                _ = src.copyBytes(to: dest)
            }
        }

        // Breadcrumb before the FFI call (9.5.2): on device
        // the store died 1-2 seconds after showing its UI,
        // right as the delayed launch work reached the
        // device connection. Naming this step in both logs
        // (launch log in the guest, refresh log during
        // install/refresh/recovery) is what distinguishes
        // "killed in the tunnel FFI" from every other
        // launch-work suspect.
        LaunchDiagnostics.step("トンネル接続")
        RefreshDiagnostics.step("トンネル接続（FFI呼び出し）")
        var tunnel = TunnelHandles()
        let ffiError = hostname.withCString { hostnamePtr in
            withUnsafePointer(to: &storage) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    tunnel_create_rppairing(
                        sa,
                        socklen_t(MemoryLayout<sockaddr_in>.size),
                        hostnamePtr,
                        pairingFile,
                        nil,
                        nil,
                        &tunnel.adapter,
                        &tunnel.handshake
                    )
                }
            }
        }
        if let ffiError {
            tunnel.free()
            try Self.check(ffiError, "デバイスへのトンネル接続に失敗しました")
        }
        guard tunnel.adapter != nil, tunnel.handshake != nil else {
            tunnel.free()
            throw DeviceError.invalidResponse("トンネル")
        }
        RefreshDiagnostics.step("トンネル接続完了")
        // Persist the pairing file back (9.5.5): the FFI
        // header states tunnel_create_rppairing updates the
        // pairing file in place when a full pair-setup runs
        // and the caller should write it out afterwards. We
        // freed it without persisting, so after any
        // re-pairing the device expected the new keys while
        // every later tunnel presented the stale file —
        // a state where tunnel creation can succeed and
        // the first service connection then dies. Write it
        // back to the same path; failure is non-fatal (the
        // tunnel itself is already up).
        RefreshDiagnostics.step("ペアリングファイル書き戻し")
        if let writeError = pairingURL.path.withCString({ rp_pairing_file_write(pairingFile, $0) }) {
            idevice_error_free(writeError)
        }
        return tunnel
    }

    func connect() throws {
        // Only ever called from withHandles, which holds
        // operationLock, so tunnel creation itself is
        // already serialized. The state lock is taken only
        // to inspect/store the handles (9.5.5): holding it
        // across createTunnel blocked isConnected polling
        // on the main thread for the whole FFI connect,
        // freezing the UI during every connection wait.
        lock.lock()
        if disconnectPending {
            // A disconnect was requested while an operation was
            // in flight; honor it now (we hold the state lock
            // and, via withHandles, the operation lock) before
            // building a fresh tunnel.
            disconnectPending = false
            if let handshake { rsd_handshake_free(handshake); self.handshake = nil }
            if let adapter { adapter_free(adapter); self.adapter = nil }
        }
        let alreadyConnected = adapter != nil && handshake != nil
        lock.unlock()
        if alreadyConnected {
            return
        }
        let resolution = RemotePairingPortResolver.resolveDetailed(
            targetIPAddress: SettingsStore.targetIP
        )
        var tunnel: TunnelHandles
        do {
            tunnel = try createTunnel(hostname: "AltContainer", resolution: resolution)
        } catch {
            // A cached port goes stale when the VPN /
            // remotepairing service restarts on a new port.
            // Clear it and retry once with fresh discovery
            // instead of failing every recovery attempt
            // until the user reopens StickStore.
            guard resolution.source == .cached else { throw error }
            SettingsStore.cachedRemotePairingPort = nil
            RefreshDiagnostics.step("キャッシュポートで接続失敗、再探索")
            let retry = RemotePairingPortResolver.resolveDetailed(
                targetIPAddress: SettingsStore.targetIP,
                allowCached: false
            )
            tunnel = try createTunnel(hostname: "AltContainer", resolution: retry)
        }
        lock.lock()
        adapter = tunnel.adapter
        handshake = tunnel.handshake
        lock.unlock()
        tunnel.adapter = nil
        tunnel.handshake = nil
    }

    func disconnect() {
        // Never free the handles while an operation is using
        // them (9.4.9). If an operation is in flight, defer the
        // teardown until it finishes instead of blocking the
        // caller (often the main thread).
        if operationLock.try() {
            freeHandles()
            operationLock.unlock()
        } else {
            lock.lock()
            disconnectPending = true
            lock.unlock()
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else { return }
                self.operationLock.lock()
                self.freeHandles()
                self.operationLock.unlock()
            }
        }
    }

    private func freeHandles() {
        lock.lock()
        defer { lock.unlock() }
        disconnectPending = false
        if let handshake { rsd_handshake_free(handshake); self.handshake = nil }
        if let adapter { adapter_free(adapter); self.adapter = nil }
    }

    private func withHandles<T>(_ body: (OpaquePointer, OpaquePointer) throws -> T) throws -> T {
        operationLock.lock()
        defer { operationLock.unlock() }
        try connect()
        lock.lock()
        let adapter = self.adapter
        let handshake = self.handshake
        lock.unlock()
        guard let adapter, let handshake else {
            throw DeviceError.notConnected
        }
        return try body(adapter, handshake)
    }

    // MARK: Device info

    /// Lightweight connection probe. 9.5.4 reduced it to
    /// tunnel + lockdownd UDID; 9.5.5 drops lockdownd from
    /// the probe entirely: on device the process exits
    /// right after 「トンネル接続完了」, inside the first
    /// RSD service connection, so the connection wait must
    /// not depend on that call. Tunnel creation success
    /// is the connected signal; the first real service
    /// call (AFC / installation_proxy during install) is
    /// breadcrumbed individually below, so if it still
    /// dies there the step name says exactly which call.
    func probeConnection() throws {
        RefreshDiagnostics.step("接続確認（トンネル）")
        try withHandles { _, _ in }
    }

    /// Last-resort UDID lookup (9.5.6). On device
    /// (9.5.5) the process exited inside this call:
    /// breadcrumb 「UDID取得」 was written, tunnel
    /// creation and lockdownd_connect_rsd had already
    /// succeeded, so the fatal call is
    /// lockdownd_get_value itself (or the plist string
    /// extraction after it). StikDebug — the source of
    /// this FFI library — never uses lockdownd: its
    /// flow is tunnel -> remote_server + debug_proxy.
    /// There is therefore no known-good on-device
    /// precedent for lockdownd over this RSD tunnel,
    /// and the signing pipeline now takes the UDID
    /// from the embedded profile's ProvisionedDevices
    /// (see SigningPipeline) and only falls back here
    /// when the profile carries none. The plist value
    /// is decoded through plist_to_bin +
    /// PropertyListSerialization (the same path
    /// installedApps uses) instead of
    /// plist_get_string_val/plist_mem_free, and each
    /// sub-step is breadcrumbed separately so a
    /// remaining failure names the exact call.
    func deviceUDID() throws -> String {
        try withHandles { adapter, handshake in
            RefreshDiagnostics.step("lockdownd接続（UDID）")
            var client: OpaquePointer?
            try Self.check(lockdownd_connect_rsd(adapter, handshake, &client), "lockdowndへの接続に失敗しました")
            guard let client else { throw DeviceError.notConnected }
            defer { lockdownd_client_free(client) }

            RefreshDiagnostics.step("UDID取得（lockdownd_get_value）")
            var value: plist_t?
            try Self.check(
                "UniqueDeviceID".withCString { lockdownd_get_value(client, $0, nil, &value) },
                "UDIDの取得に失敗しました"
            )
            guard let value else { throw DeviceError.invalidResponse("UDID") }
            defer { plist_free(value) }
            RefreshDiagnostics.step("UDID取得（plist解析）")
            var binary: UnsafeMutablePointer<CChar>?
            var binaryLength: UInt32 = 0
            guard plist_to_bin(value, &binary, &binaryLength) == PLIST_ERR_SUCCESS,
                  let binary, binaryLength > 0 else {
                throw DeviceError.invalidResponse("UDID")
            }
            let data = Data(bytes: binary, count: Int(binaryLength))
            plist_mem_free(binary)
            guard let udid = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? String,
                  !udid.isEmpty else {
                throw DeviceError.invalidResponse("UDID")
            }
            RefreshDiagnostics.step("UDID取得完了")
            return udid
        }
    }

    // MARK: Installed apps

    struct InstalledAppInfo: Identifiable {
        var id: String { bundleID }
        let bundleID: String
        let name: String
        let version: String
        let isDeveloperApp: Bool
        /// installation_proxy "ApplicationType" == "User". The
        /// raw list also contains every system app (hundreds),
        /// which are neither installable nor refreshable here.
        let isUserApp: Bool
    }

    func installedApps() throws -> [InstalledAppInfo] {
        try withHandles { adapter, handshake in
            LaunchDiagnostics.step("インストール済みアプリ取得")
            RefreshDiagnostics.step("インストール済みアプリ取得")
            RefreshDiagnostics.step("installation_proxy接続")
            var client: OpaquePointer?
            try Self.check(installation_proxy_connect_rsd(adapter, handshake, &client), "インストールプロキシへの接続に失敗しました")
            guard let client else { throw DeviceError.notConnected }
            defer { installation_proxy_client_free(client) }

            RefreshDiagnostics.step("アプリ一覧取得（FFI）")
            var rawApps: UnsafeMutableRawPointer?
            var count = 0
            try Self.check(
                installation_proxy_get_apps(client, nil, nil, 0, &rawApps, &count),
                "インストール済みアプリの取得に失敗しました"
            )
            // Sanity-bound the count before walking the
            // array (9.5.5): a corrupt count from the FFI
            // would turn the loop below into an
            // out-of-bounds read.
            guard count >= 0, count <= 100_000 else {
                throw DeviceError.invalidResponse("アプリ一覧の件数")
            }
            guard let rawApps, count > 0 else { return [] }
            let apps = rawApps.assumingMemoryBound(to: plist_t?.self)
            defer {
                for index in 0..<count {
                    plist_free(apps[index])
                }
                idevice_data_free(
                    rawApps.assumingMemoryBound(to: UInt8.self),
                    UInt(count * MemoryLayout<plist_t?>.stride)
                )
            }

            var results: [InstalledAppInfo] = []
            for index in 0..<count {
                guard let app = apps[index] else { continue }
                var binary: UnsafeMutablePointer<CChar>?
                var binaryLength: UInt32 = 0
                guard plist_to_bin(app, &binary, &binaryLength) == PLIST_ERR_SUCCESS,
                      let binary, binaryLength > 0 else { continue }
                let data = Data(bytes: binary, count: Int(binaryLength))
                plist_mem_free(binary)
                guard let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                      let bundleID = dict["CFBundleIdentifier"] as? String else { continue }
                let name = (dict["CFBundleDisplayName"] as? String) ?? (dict["CFBundleName"] as? String) ?? bundleID
                let version = (dict["CFBundleShortVersionString"] as? String) ?? ""
                let signer = dict["SignerIdentity"] as? String
                let applicationType = dict["ApplicationType"] as? String
                results.append(InstalledAppInfo(
                    bundleID: bundleID,
                    name: name,
                    version: version,
                    isDeveloperApp: signer != nil && signer != "Apple iPhone OS Application Signing",
                    isUserApp: applicationType == "User"
                ))
            }
            return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    // MARK: Install / uninstall

    private final class ProgressBox {
        var handler: ((Double) -> Void)?
    }

    /// Stages the package through AFC into /PublicStaging
    /// and returns the remote path (9.5.7: split from the
    /// install execution so the caller can pause between
    /// transfer and install — reinstalling StickContainer
    /// over itself terminates this process during the
    /// install, and the user is asked to confirm that
    /// final step after the transfer has completed).
    /// Progress is 0...1 for the transfer alone.
    func stageIPA(at fileURL: URL, progress: @escaping (Double) -> Void) throws -> String {
        try withHandles { adapter, handshake in
            // Each FFI call gets its own breadcrumb (9.5.5):
            // on device the process exits inside the first
            // RSD service connection after tunnel creation,
            // and the step name must identify the exact call.
            RefreshDiagnostics.step("AFC接続")
            var afc: OpaquePointer?
            try Self.check(afc_client_connect_rsd(adapter, handshake, &afc), "AFCへの接続に失敗しました")
            guard let afc else { throw DeviceError.notConnected }
            defer { afc_client_free(afc) }

            RefreshDiagnostics.step("ステージング準備")
            _ = afc_make_directory(afc, "/PublicStaging")
            let remoteName = fileURL.lastPathComponent
            let remotePath = "/PublicStaging/\(remoteName)"

            var fileHandle: OpaquePointer?
            try Self.check(
                remotePath.withCString { afc_file_open(afc, $0, AfcFopenMode(rawValue: 4), &fileHandle) },
                "ステージングファイルの作成に失敗しました"
            )
            guard let fileHandle else { throw DeviceError.notConnected }

            RefreshDiagnostics.step("パッケージ転送")
            let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
            let chunkSize = 1 << 20
            var offset = 0
            do {
                while offset < data.count {
                    let length = min(chunkSize, data.count - offset)
                    let chunk = data.subdata(in: offset..<(offset + length))
                    try chunk.withUnsafeBytes { raw in
                        try Self.check(
                            afc_file_write(fileHandle, raw.baseAddress!.assumingMemoryBound(to: UInt8.self), length),
                            "パッケージの転送に失敗しました"
                        )
                    }
                    offset += length
                    progress(Double(offset) / Double(max(data.count, 1)))
                }
            } catch {
                afc_file_close(fileHandle)
                throw error
            }
            afc_file_close(fileHandle)
            RefreshDiagnostics.step("パッケージ転送完了")
            return remotePath
        }
    }

    /// Installs a package previously staged by stageIPA.
    /// Progress is 0...1 for the install alone. When the
    /// staged package is StickContainer itself, iOS
    /// terminates this process while the bundle is
    /// replaced — the caller records that expected
    /// termination before calling this (9.5.7).
    func installStagedIPA(remotePath: String, progress: @escaping (Double) -> Void) throws {
        try withHandles { adapter, handshake in
            RefreshDiagnostics.step("installation_proxy接続（インストール）")
            var client: OpaquePointer?
            try Self.check(installation_proxy_connect_rsd(adapter, handshake, &client), "インストールプロキシへの接続に失敗しました")
            guard let client else { throw DeviceError.notConnected }
            defer { installation_proxy_client_free(client) }

            let box = ProgressBox()
            box.handler = progress
            let context = Unmanaged.passRetained(box).toOpaque()
            let callback: @convention(c) (UInt64, UnsafeMutableRawPointer?) -> Void = { percent, context in
                guard let context else { return }
                let box = Unmanaged<ProgressBox>.fromOpaque(context).takeUnretainedValue()
                box.handler?(Double(min(percent, 100)) / 100.0)
            }
            RefreshDiagnostics.step("インストール実行（FFI）")
            let ffiError = remotePath.withCString {
                installation_proxy_install_with_callback(client, $0, nil, callback, context)
            }
            Unmanaged<ProgressBox>.fromOpaque(context).release()
            try Self.check(ffiError, "インストールに失敗しました")
            progress(1.0)
        }
    }

    func installIPA(at fileURL: URL, progress: @escaping (Double) -> Void) throws {
        let remotePath = try stageIPA(at: fileURL) { fraction in
            progress(0.5 * fraction)
        }
        try installStagedIPA(remotePath: remotePath) { fraction in
            progress(0.5 + 0.5 * fraction)
        }
    }

    func uninstall(bundleID: String) throws {
        try withHandles { adapter, handshake in
            RefreshDiagnostics.step("installation_proxy接続（アンインストール）")
            var client: OpaquePointer?
            try Self.check(installation_proxy_connect_rsd(adapter, handshake, &client), "インストールプロキシへの接続に失敗しました")
            guard let client else { throw DeviceError.notConnected }
            defer { installation_proxy_client_free(client) }
            try Self.check(
                bundleID.withCString { installation_proxy_uninstall(client, $0, nil) },
                "アンインストールに失敗しました"
            )
        }
    }

    // MARK: JIT

    /// Enables JIT for the given app: launches it suspended through
    /// process control on a fresh tunnel, attaches the debugserver,
    /// then detaches so it keeps running with JIT enabled.
    /// Mirrors StikDebug's flow. Returns log lines.
    func enableJIT(bundleID: String, log: @escaping (String) -> Void) throws {
        // Own tunnel, but the same FFI library: keep it from
        // overlapping other device operations (9.4.9).
        operationLock.lock()
        defer { operationLock.unlock() }
        var tunnel = try createTunnel(hostname: "AltContainerJIT")
        defer { tunnel.free() }
        guard let adapter = tunnel.adapter, let handshake = tunnel.handshake else {
            throw DeviceError.notConnected
        }

        RefreshDiagnostics.step("remote_server接続（JIT）")
        var remoteServer: OpaquePointer?
        try Self.check(remote_server_connect_rsd(adapter, handshake, &remoteServer), "リモートサーバーへの接続に失敗しました")
        guard let remoteServer else { throw DeviceError.notConnected }
        defer { remote_server_free(remoteServer) }

        RefreshDiagnostics.step("debug_proxy接続（JIT）")
        var debugProxy: OpaquePointer?
        try Self.check(debug_proxy_connect_rsd(adapter, handshake, &debugProxy), "デバッグサーバーへの接続に失敗しました")
        guard let debugProxy else { throw DeviceError.notConnected }
        defer { debug_proxy_free(debugProxy) }

        var processControl: OpaquePointer?
        try Self.check(process_control_new(remoteServer, &processControl), "プロセス制御の開始に失敗しました")
        guard let processControl else { throw DeviceError.notConnected }
        defer { process_control_free(processControl) }

        var pid: UInt64 = 0
        try Self.check(
            bundleID.withCString {
                process_control_launch_app(processControl, $0, nil, 0, nil, 0, true, false, &pid)
            },
            "アプリの起動に失敗しました"
        )
        log("アプリを起動しました（PID \(pid)）")

        debug_proxy_send_ack(debugProxy)
        debug_proxy_send_ack(debugProxy)

        func sendCommand(_ command: String) throws -> String {
            guard let handle = debugserver_command_new(command, nil, 0) else {
                throw DeviceError.invalidResponse("コマンド作成: \(command)")
            }
            var response: UnsafeMutablePointer<CChar>?
            let ffiError = debug_proxy_send_command(debugProxy, handle, &response)
            debugserver_command_free(handle)
            if let ffiError {
                if let response { idevice_string_free(response) }
                try Self.check(ffiError, "デバッグコマンドに失敗しました: \(command)")
            }
            defer {
                if let response { idevice_string_free(response) }
            }
            guard let response else { return "" }
            return String(cString: response)
        }

        let noAck = try sendCommand("QStartNoAckMode")
        log("QStartNoAckMode: \(noAck)")
        debug_proxy_set_ack_mode(debugProxy, 0)

        let attach = try sendCommand("vAttach;\(String(pid, radix: 16))")
        log("アタッチ応答: \(attach)")

        let detach = try sendCommand("D")
        log("デタッチ応答: \(detach)")
        log("JITを有効化しました")
    }
}
