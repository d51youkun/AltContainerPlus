//
//  SharedAccountStorage.swift
//  StickContainer (host + integrated store)
//
//  Account state shared between the StickContainer host and the
//  StickStore guest. The store's home lives inside the host
//  container (Documents/Store), so both sides can reach the same
//  physical directory:
//
//    host:  <host Documents>/Store/Library/SharedAccount
//    store: <store Library>/SharedAccount        (same place)
//
//  The keychain cannot serve as the shared store: the guest runs
//  with its own keychain access group, so items written by one
//  side are not reliably visible to the other (the reason the
//  certificate file mirror exists). Saved accounts — credentials,
//  session tokens, team and the developer certificate — therefore
//  live in one JSON file here, written atomically with file
//  protection. The anisette identity is shared for the same
//  reason: a session token is issued to one machine identity, and
//  the other side presenting a different identity looks like a
//  different machine to Apple.
//
//  This file is compiled into BOTH the host framework and the
//  store app (the build scripts copy it, together with
//  AccountStore / AnisetteClient / Keychain / CertMirror /
//  InstallIdentity, into the host sources). Keep it free of
//  store-only or host-only dependencies.
//

import Foundation

/// One saved Apple ID account, with everything needed to switch
/// back to it without re-typing the password: credentials, the
/// developer session, the chosen team and the developer
/// certificate created for it.
struct SavedAccountRecord: Codable, Identifiable {
    var appleID: String
    var password: String
    var accountIdentifier: String?
    var dsid: String?
    var authToken: String?
    var teamIdentifier: String?
    var teamName: String?
    var certificateP12: Data?
    var certificateSerial: String?
    var lastUsedAt: Date

    var id: String { appleID.lowercased() }
}

/// UI-facing summary of a saved account (no secrets).
struct SavedAccountSummary: Identifiable {
    let appleID: String
    let teamName: String?
    let teamIdentifier: String?
    let hasCertificate: Bool
    let isActive: Bool

    var id: String { appleID.lowercased() }
}

enum SharedAccountStorage {
    struct State: Codable {
        var accounts: [SavedAccountRecord] = []
        var activeAppleID: String?
        // Anisette identity (shared machine identity).
        var anisetteIdentity: Data?
        var anisetteADIPB: Data?
        var anisetteClientInfo: String?
        // Anisette server preference (SideStore priority).
        var preferredAnisetteServer: String?
        var anisetteServerIsManual: Bool = false
        var anisettePriorityAligned: Bool = false
    }

    /// True when running as the store guest (or standalone
    /// store), false in the host. Same path-based detection
    /// as storeHome below.
    static var isStoreGuest: Bool {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return library.path.hasSuffix("/Documents/Store/Library")
            || Bundle.main.bundleIdentifier == "com.altcontainer.store"
    }

    /// The store guest's home directory, from either side.
    ///
    /// Side detection is path-based, not bundle-based: the guest
    /// runs inside the host process, so Bundle.main is the host
    /// bundle on both sides. What differs is the redirected home:
    /// in the store guest, Library is
    /// <host Documents>/Store/Library; in the host it is the
    /// container's own Library.
    static var storeHome: URL {
        let fm = FileManager.default
        let library = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        if library.path.hasSuffix("/Documents/Store/Library")
            || Bundle.main.bundleIdentifier == "com.altcontainer.store" {
            // Store guest (or standalone): Library is
            // <store home>/Library, so the parent is the store home.
            return library.deletingLastPathComponent()
        }
        // Host: the store home is Documents/Store.
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Store", isDirectory: true)
    }

    static var directory: URL {
        storeHome
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("SharedAccount", isDirectory: true)
    }

    /// Where CertMirror keeps its files, from either side.
    static var certMirrorDirectory: URL {
        storeHome
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("CertMirror", isDirectory: true)
    }

    private static var fileURL: URL {
        directory.appendingPathComponent("accounts.json")
    }

    static func load() -> State {
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(State.self, from: data) else {
            return State()
        }
        return state
    }

    static func save(_ state: State) {
        let dir = directory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Read-modify-write helper.
    static func update(_ mutate: (inout State) -> Void) {
        var state = load()
        mutate(&state)
        save(state)
    }
}

/// Launch breadcrumbs (9.4.9; moved here in 9.5.0 so
/// AccountStore — compiled into both host and store — can
/// start the log before any other store object exists.
/// The host never calls it; only the store brackets its
/// launch). The StickStore launch crash
/// ("開いた瞬間") left no trace: RefreshDiagnostics only
/// covers install/refresh runs. This log brackets the launch
/// sequence instead — begin() in AccountStore.init (the
/// earliest store object created at launch),
/// step() at each launch phase, end() once the App-level
/// launch task (inbox + certificate ensure) completes. If a
/// launch dies mid-sequence, the next launch finds BEGIN
/// without END and names the last step reached.
enum LaunchDiagnostics {
    private static var fileURL: URL {
        SharedAccountStorage.storeHome
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchDiagnostics.log")
    }

    private static let lock = NSLock()
    private static let interruptedKey = "interruptedLaunchStep"
    private static var beginDate: Date?

    /// Starts a fresh launch log. If the previous launch left
    /// BEGIN without END, its last step is stashed for
    /// consumeInterruptedStep() before the log is reset.
    static func begin() {
        // Store guest only (9.5.0): AccountStore also runs in
        // the host (shared sources), and a host-side begin()
        // would reset the store's launch log and fabricate an
        // interrupted launch on the next store open.
        guard SharedAccountStorage.isStoreGuest else { return }
        lock.lock()
        defer { lock.unlock() }
        beginDate = Date()
        if let contents = try? String(contentsOf: fileURL, encoding: .utf8) {
            let lines = contents.split(separator: "\n").map(String.init)
            if let beginIndex = lines.lastIndex(where: { $0.hasPrefix("BEGIN") }),
               !lines[beginIndex...].contains(where: { $0.hasPrefix("END") }) {
                let lastStep = lines[beginIndex...]
                    .last(where: { $0.hasPrefix("STEP ") })
                    .map { String($0.dropFirst("STEP ".count)) } ?? "開始直後"
                UserDefaults.standard.set(lastStep, forKey: interruptedKey)
            }
        }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? "BEGIN launch\n".write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// How much longer launch work should wait so the first
    /// screen can render before device FFI, inbox handling,
    /// source fetching or certificate preparation starts
    /// (9.5.1 safe launch). Zero outside the store guest or
    /// once the minimum interval has elapsed.
    static func initialDelayRemaining(minimum: TimeInterval = 1.2) -> TimeInterval {
        guard SharedAccountStorage.isStoreGuest else { return 0 }
        lock.lock()
        defer { lock.unlock() }
        guard let beginDate else { return 0 }
        return max(0, minimum - Date().timeIntervalSince(beginDate))
    }

    static func step(_ step: String) {
        guard SharedAccountStorage.isStoreGuest else { return }
        lock.lock()
        defer { lock.unlock() }
        append("STEP \(step)\n")
    }

    static func end() {
        guard SharedAccountStorage.isStoreGuest else { return }
        lock.lock()
        defer { lock.unlock() }
        append("END launch\n")
    }

    /// Returns (and clears) the step the previous launch died
    /// in, if any.
    static func consumeInterruptedStep() -> String? {
        let step = UserDefaults.standard.string(forKey: interruptedKey)
        if step != nil {
            UserDefaults.standard.removeObject(forKey: interruptedKey)
        }
        return step
    }

    private static func append(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.synchronize()
        } else {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
