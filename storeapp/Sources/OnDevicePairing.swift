//
//  OnDevicePairing.swift
//  AltContainer integrated store
//
//  Creates a pairing file on the device itself, so the store no
//  longer depends on a file produced elsewhere (LL Pair, a Mac,
//  the host's import). A fresh RPPairing identity is generated
//  and pair-setup runs against this device's own RemotePairing
//  service, reached through the LocalDevVPN address — the same
//  endpoint the tunnel uses. During pair-setup the device shows
//  a 6-digit code in a system dialog; the user reads it and
//  types it into this app, the FFI callback hands it back, and
//  the completed pairing file is saved as the canonical
//  pairingFile.plist. Later connections pair-verify against it
//  and need no code.
//
//  The PIN hand-off mirrors StikDebug's Apple TV pairing
//  session: the C callback blocks on a condition until the UI
//  submits a code (or cancels).
//

import Combine
import Foundation

/// Blocking hand-off for the pairing code between the UI and
/// the FFI callback thread.
final class PairingPINSession: @unchecked Sendable {
    private let condition = NSCondition()
    private var pin: String?
    private var cancelled = false
    private var returnedPIN: UnsafeMutablePointer<CChar>?
    /// Invoked (on the FFI thread) when the library asks for the
    /// code; used to switch the UI into code-entry mode.
    var onRequest: (() -> Void)?

    deinit {
        free(returnedPIN)
    }

    func requestPIN() -> UnsafePointer<CChar>? {
        onRequest?()
        condition.lock()
        while pin == nil && !cancelled {
            condition.wait()
        }
        let value = pin ?? ""
        returnedPIN = strdup(value)
        condition.unlock()
        return returnedPIN.map { UnsafePointer($0) }
    }

    func submit(_ pin: String) {
        condition.lock()
        self.pin = pin
        condition.signal()
        condition.unlock()
    }

    func cancel() {
        condition.lock()
        cancelled = true
        condition.signal()
        condition.unlock()
    }
}

private let onDevicePairingPINCallback: @convention(c) (UnsafeMutableRawPointer?) -> UnsafePointer<CChar>? = { context in
    guard let context else { return nil }
    return Unmanaged<PairingPINSession>.fromOpaque(context).takeUnretainedValue().requestPIN()
}

@MainActor
final class OnDevicePairingService: ObservableObject {
    static let shared = OnDevicePairingService()

    enum Phase: Equatable {
        case idle
        case working
        case waitingForPIN
        case succeeded
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle

    var isRunning: Bool {
        phase == .working || phase == .waitingForPIN
    }

    private var session: PairingPINSession?

    private init() {}

    func start() {
        guard !isRunning else { return }
        phase = .working
        let session = PairingPINSession()
        self.session = session
        session.onRequest = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.session === session, self.phase == .working else { return }
                self.phase = .waitingForPIN
            }
        }
        Task.detached(priority: .userInitiated) {
            let outcome = Self.performPairing(session: session)
            await MainActor.run { [weak self] in
                // A cancelled (or superseded) run must not
                // overwrite the state the user already sees.
                guard let self, self.session === session else { return }
                self.session = nil
                switch outcome {
                case .success:
                    self.phase = .succeeded
                    // The next connection should use the new file.
                    DeviceLink.shared.disconnect()
                case .failure(let message):
                    self.phase = .failed(message)
                }
            }
        }
    }

    func submitPIN(_ pin: String) {
        guard pin.count == 6, pin.allSatisfy({ $0.isNumber }) else { return }
        session?.submit(pin)
        if phase == .waitingForPIN {
            phase = .working
        }
    }

    /// Best-effort cancel: if the library is waiting for the
    /// code, returning an empty code aborts the pair-setup. A
    /// connection attempt already inside the library finishes
    /// on its own; its result is discarded.
    func cancel() {
        session?.cancel()
        session = nil
        phase = .idle
    }

    func reset() {
        guard !isRunning else { return }
        phase = .idle
    }

    // MARK: FFI work (off the main actor)

    private enum PairingOutcome {
        case success
        case failure(String)
    }

    nonisolated private static func ffiMessage(_ error: UnsafeMutablePointer<IdeviceFfiError>, fallback: String) -> String {
        // validatingUTF8 (9.5.5): never trap while already
        // handling an FFI error.
        let detail = error.pointee.message.flatMap { String(validatingUTF8: $0) }
        idevice_error_free(error)
        guard let detail, !detail.isEmpty else { return fallback }
        return "\(fallback): \(detail)"
    }

    nonisolated private static func performPairing(session: PairingPINSession) -> PairingOutcome {
        DeviceLink.ensureLoggerInitialized()
        var pairingFile: OpaquePointer?
        if let error = "AltContainer".withCString({ rp_pairing_file_generate($0, &pairingFile) }) {
            return .failure(ffiMessage(error, fallback: "ペアリングファイルの生成に失敗しました"))
        }
        guard let pairingFile else {
            return .failure("ペアリングファイルの生成に失敗しました")
        }
        defer { rp_pairing_file_free(pairingFile) }

        let targetIP = SettingsStore.targetIP
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        let parsed = targetIP.withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }
        guard parsed == 1 else {
            return .failure("接続先IPアドレスが不正です")
        }
        let port = RemotePairingPortResolver.resolve(targetIPAddress: targetIP)
        addr.sin_port = port.bigEndian

        var storage = sockaddr_storage()
        withUnsafeMutableBytes(of: &storage) { dest in
            withUnsafeBytes(of: &addr) { src in
                _ = src.copyBytes(to: dest)
            }
        }

        let context = Unmanaged.passUnretained(session).toOpaque()
        var peer: UnsafeMutablePointer<RpPairingPeerDeviceC>?
        let pairError = withUnsafePointer(to: &storage) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                "AltContainer".withCString { name in
                    rppairing_pair_network(
                        sa,
                        socklen_t(MemoryLayout<sockaddr_in>.size),
                        name,
                        pairingFile,
                        onDevicePairingPINCallback,
                        context,
                        &peer
                    )
                }
            }
        }
        if let peer {
            rppairing_peer_device_free(peer)
        }
        if let pairError {
            return .failure(ffiMessage(pairError, fallback: "ペアリングに失敗しました。LocalDevVPNがオンになっているか確認してください"))
        }

        let destination = PairingStore.canonicalPairingFileURL
        if let error = destination.path.withCString({ rp_pairing_file_write(pairingFile, $0) }) {
            return .failure(ffiMessage(error, fallback: "ペアリングファイルの保存に失敗しました"))
        }
        return .success
    }
}
