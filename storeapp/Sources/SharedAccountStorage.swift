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
