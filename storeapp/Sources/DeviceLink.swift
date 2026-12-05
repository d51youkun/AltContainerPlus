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
        let detail = error.pointee.message.map { String(cString: $0) } ?? context
        idevice_error_free(error)
        throw DeviceError.ffi(code: code, message: detail == context ? context : "\(context): \(detail)")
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
        return tunnel
    }

    func connect() throws {
        lock.lock()
        defer { lock.unlock() }
        if disconnectPending {
            // A disconnect was requested while an operation was
            // in flight; honor it now (we hold the state lock
            // and, via withHandles, the operation lock) before
            // building a fresh tunnel.
            disconnectPending = false
            if let handshake { rsd_handshake_free(handshake); self.handshake = nil }
            if let adapter { adapter_free(adapter); self.adapter = nil }
        }
        if adapter != nil && handshake != nil {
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
        adapter = tunnel.adapter
        handshake = tunnel.handshake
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

    /// Lightweight connection probe (9.5.4): tunnel +
    /// lockdownd UDID only. The connection wait used to
    /// probe with installedApps(), which pulls the full
    /// installation_proxy app list (hundreds of plists)
    /// through the FFI on every retry — the heaviest call
    /// in this file, and the one in flight when the
    /// host-side recovery exited during the connection
    /// wait on device (9.5.3).
    func probeConnection() throws {
        _ = try deviceUDID()
    }

    func deviceUDID() throws -> String {
        try withHandles { adapter, handshake in
            var client: OpaquePointer?
            try Self.check(lockdownd_connect_rsd(adapter, handshake, &client), "lockdowndへの接続に失敗しました")
            guard let client else { throw DeviceError.notConnected }
            defer { lockdownd_client_free(client) }

            var value: plist_t?
            try Self.check(
                "UniqueDeviceID".withCString { lockdownd_get_value(client, $0, nil, &value) },
                "UDIDの取得に失敗しました"
            )
            guard let value else { throw DeviceError.invalidResponse("UDID") }
            defer { plist_free(value) }
            var cString: UnsafeMutablePointer<CChar>?
            plist_get_string_val(value, &cString)
            guard let cString else { throw DeviceError.invalidResponse("UDID") }
            defer { plist_mem_free(cString) }
            return String(cString: cString)
        }
    }

    func deviceName() -> String? {
        try? withHandles { adapter, handshake in
            var client: OpaquePointer?
            try Self.check(lockdownd_connect_rsd(adapter, handshake, &client), "lockdownd")
            guard let client else { throw DeviceError.notConnected }
            defer { lockdownd_client_free(client) }
            var value: plist_t?
            try Self.check("DeviceName".withCString { lockdownd_get_value(client, $0, nil, &value) }, "DeviceName")
            guard let value else { throw DeviceError.invalidResponse("DeviceName") }
            defer { plist_free(value) }
            var cString: UnsafeMutablePointer<CChar>?
            plist_get_string_val(value, &cString)
            guard let cString else { throw DeviceError.invalidResponse("DeviceName") }
            defer { plist_mem_free(cString) }
            return String(cString: cString)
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
            var client: OpaquePointer?
            try Self.check(installation_proxy_connect_rsd(adapter, handshake, &client), "インストールプロキシへの接続に失敗しました")
            guard let client else { throw DeviceError.notConnected }
            defer { installation_proxy_client_free(client) }

            var rawApps: UnsafeMutableRawPointer?
            var count = 0
            try Self.check(
                installation_proxy_get_apps(client, nil, nil, 0, &rawApps, &count),
                "インストール済みアプリの取得に失敗しました"
            )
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

    func installIPA(at fileURL: URL, progress: @escaping (Double) -> Void) throws {
        try withHandles { adapter, handshake in
            // 1. Stage the package through AFC into /PublicStaging.
            var afc: OpaquePointer?
            try Self.check(afc_client_connect_rsd(adapter, handshake, &afc), "AFCへの接続に失敗しました")
            guard let afc else { throw DeviceError.notConnected }
            defer { afc_client_free(afc) }

            _ = afc_make_directory(afc, "/PublicStaging")
            let remoteName = fileURL.lastPathComponent
            let remotePath = "/PublicStaging/\(remoteName)"

            var fileHandle: OpaquePointer?
            try Self.check(
                remotePath.withCString { afc_file_open(afc, $0, AfcFopenMode(rawValue: 4), &fileHandle) },
                "ステージングファイルの作成に失敗しました"
            )
            guard let fileHandle else { throw DeviceError.notConnected }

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
                    progress(0.5 * Double(offset) / Double(max(data.count, 1)))
                }
            } catch {
                afc_file_close(fileHandle)
                throw error
            }
            afc_file_close(fileHandle)

            // 2. Install the staged package.
            var client: OpaquePointer?
            try Self.check(installation_proxy_connect_rsd(adapter, handshake, &client), "インストールプロキシへの接続に失敗しました")
            guard let client else { throw DeviceError.notConnected }
            defer { installation_proxy_client_free(client) }

            let box = ProgressBox()
            box.handler = { value in progress(0.5 + 0.5 * value) }
            let context = Unmanaged.passRetained(box).toOpaque()
            let callback: @convention(c) (UInt64, UnsafeMutableRawPointer?) -> Void = { percent, context in
                guard let context else { return }
                let box = Unmanaged<ProgressBox>.fromOpaque(context).takeUnretainedValue()
                box.handler?(Double(min(percent, 100)) / 100.0)
            }
            let ffiError = remotePath.withCString {
                installation_proxy_install_with_callback(client, $0, nil, callback, context)
            }
            Unmanaged<ProgressBox>.fromOpaque(context).release()
            try Self.check(ffiError, "インストールに失敗しました")
            progress(1.0)
        }
    }

    func uninstall(bundleID: String) throws {
        try withHandles { adapter, handshake in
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

        var remoteServer: OpaquePointer?
        try Self.check(remote_server_connect_rsd(adapter, handshake, &remoteServer), "リモートサーバーへの接続に失敗しました")
        guard let remoteServer else { throw DeviceError.notConnected }
        defer { remote_server_free(remoteServer) }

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
