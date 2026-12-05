//
//  AccountStore.swift
//  AltContainer integrated store
//
//  Apple ID account state: sign-in goes through AltSign's
//  ALTAppleAPI.authenticate (GSA SRP) with anisette data from
//  AnisetteClient (the AltStore Classic recipe). The session token
//  and the developer certificate are kept in the keychain so refresh
//  works across launches without re-typing the password; the
//  password itself is also kept (like AltStore does) so an expired
//  session can be renewed silently, asking for a 2FA code only when
//  Apple demands one.
//

import Foundation

enum AltAPI {
    static func authenticate(appleID: String, password: String, anisetteData: ALTAnisetteData, verificationHandler: @escaping (@escaping (String?) -> Void) -> Void) async throws -> (ALTAccount, ALTAppleAPISession) {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.authenticate(appleID: appleID, password: password, anisetteData: anisetteData, verificationHandler: verificationHandler) { account, session, error in
                if let account, let session {
                    continuation.resume(returning: (account, session))
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "サインインに失敗しました"]))
                }
            }
        }
    }

    static func fetchTeams(account: ALTAccount, session: ALTAppleAPISession) async throws -> [ALTTeam] {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.fetchTeams(for: account, session: session) { teams, error in
                if let teams {
                    continuation.resume(returning: teams)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "チームの取得に失敗しました"]))
                }
            }
        }
    }

    static func fetchDevices(team: ALTTeam, session: ALTAppleAPISession) async throws -> [ALTDevice] {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.fetchDevices(for: team, session: session) { devices, error in
                if let devices {
                    continuation.resume(returning: devices)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "デバイス一覧の取得に失敗しました"]))
                }
            }
        }
    }

    static func registerDevice(name: String, identifier: String, team: ALTTeam, session: ALTAppleAPISession) async throws -> ALTDevice {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.registerDevice(name: name, identifier: identifier, team: team, session: session) { device, error in
                if let device {
                    continuation.resume(returning: device)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "デバイスの登録に失敗しました"]))
                }
            }
        }
    }

    static func fetchCertificates(team: ALTTeam, session: ALTAppleAPISession) async throws -> [ALTCertificate] {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.fetchCertificates(for: team, session: session) { certificates, error in
                if let certificates {
                    continuation.resume(returning: certificates)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "証明書一覧の取得に失敗しました"]))
                }
            }
        }
    }

    static func addCertificate(machineName: String, team: ALTTeam, session: ALTAppleAPISession) async throws -> ALTCertificate {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.addCertificate(machineName: machineName, to: team, session: session) { certificate, error in
                if let certificate {
                    continuation.resume(returning: certificate)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "証明書の作成に失敗しました"]))
                }
            }
        }
    }

    static func fetchAppIDs(team: ALTTeam, session: ALTAppleAPISession) async throws -> [ALTAppID] {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.fetchAppIDs(for: team, session: session) { appIDs, error in
                if let appIDs {
                    continuation.resume(returning: appIDs)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "App ID一覧の取得に失敗しました"]))
                }
            }
        }
    }

    static func addAppID(name: String, bundleIdentifier: String, team: ALTTeam, session: ALTAppleAPISession) async throws -> ALTAppID {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.addAppID(withName: name, bundleIdentifier: bundleIdentifier, team: team, session: session) { appID, error in
                if let appID {
                    continuation.resume(returning: appID)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "App IDの作成に失敗しました"]))
                }
            }
        }
    }

    static func updateAppID(_ appID: ALTAppID, team: ALTTeam, session: ALTAppleAPISession) async throws -> ALTAppID {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.update(appID, team: team, session: session) { updated, error in
                if let updated {
                    continuation.resume(returning: updated)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "App IDの更新に失敗しました"]))
                }
            }
        }
    }

    static func fetchProvisioningProfile(for appID: ALTAppID, team: ALTTeam, session: ALTAppleAPISession) async throws -> ALTProvisioningProfile {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.fetchProvisioningProfile(for: appID, team: team, session: session) { profile, error in
                if let profile {
                    continuation.resume(returning: profile)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "プロビジョニングプロファイルの取得に失敗しました"]))
                }
            }
        }
    }

    static func fetchAppGroups(team: ALTTeam, session: ALTAppleAPISession) async throws -> [ALTAppGroup] {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.fetchAppGroups(for: team, session: session) { groups, error in
                if let groups {
                    continuation.resume(returning: groups)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "Appグループ一覧の取得に失敗しました"]))
                }
            }
        }
    }

    static func addAppGroup(name: String, groupIdentifier: String, team: ALTTeam, session: ALTAppleAPISession) async throws -> ALTAppGroup {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.addAppGroup(withName: name, groupIdentifier: groupIdentifier, team: team, session: session) { group, error in
                if let group {
                    continuation.resume(returning: group)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "StickContainer", code: -1, userInfo: [NSLocalizedDescriptionKey: "Appグループの作成に失敗しました"]))
                }
            }
        }
    }

    static func assignAppID(_ appID: ALTAppID, toGroups groups: [ALTAppGroup], team: ALTTeam, session: ALTAppleAPISession) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ALTAppleAPI.shared.assign(appID, to: groups, team: team, session: session) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}

// MARK: - Account store

@MainActor
final class AccountStore: ObservableObject {
    @Published private(set) var account: ALTAccount?
    @Published private(set) var team: ALTTeam?
    @Published var isVerificationCodeNeeded = false

    private(set) var session: ALTAppleAPISession?
    private var pendingCodeCompletion: ((String?) -> Void)?

    private enum Keys {
        static let appleID = "accountAppleID"
        static let password = "accountPassword"
        static let dsid = "sessionDSID"
        static let authToken = "sessionAuthToken"
        static let accountIdentifier = "accountIdentifier"
        static let teamIdentifier = "teamIdentifier"
        static let certificateP12 = "signingCertificateP12"
        static let certificateSerial = "signingCertificateSerial"
    }

    var isSignedIn: Bool { account != nil }
    var appleID: String? { Keychain.string(forKey: Keys.appleID) }

    init() {
        if let appleID = Keychain.string(forKey: Keys.appleID),
           let identifier = Keychain.string(forKey: Keys.accountIdentifier) {
            let restored = ALTAccount()
            restored.appleID = appleID
            restored.identifier = identifier
            account = restored
        }
    }

    func submitVerificationCode(_ code: String?) {
        isVerificationCodeNeeded = false
        let completion = pendingCodeCompletion
        pendingCodeCompletion = nil
        completion?(code)
    }

    private func requestVerificationCode(_ completion: @escaping (String?) -> Void) {
        pendingCodeCompletion = completion
        isVerificationCodeNeeded = true
    }

    /// Full sign-in. Retries once with a fresh anisette identity if the
    /// first attempt fails (Apple occasionally rejects a stale adi.pb).
    func signIn(appleID: String, password: String) async throws {
        do {
            try await performSignIn(appleID: appleID, password: password)
        } catch {
            AnisetteClient.shared.resetIdentity()
            try await performSignIn(appleID: appleID, password: password)
        }
    }

    private func performSignIn(appleID: String, password: String) async throws {
        let anisetteData = try await AnisetteClient.shared.fetchAnisetteData()
        let (account, session) = try await AltAPI.authenticate(
            appleID: appleID,
            password: password,
            anisetteData: anisetteData,
            verificationHandler: { [weak self] completion in
                Task { @MainActor in
                    self?.requestVerificationCode(completion)
                }
            }
        )
        self.account = account
        self.session = session
        Keychain.setString(appleID, forKey: Keys.appleID)
        Keychain.setString(password, forKey: Keys.password)
        Keychain.setString(account.identifier, forKey: Keys.accountIdentifier)
        Keychain.setString(session.dsid, forKey: Keys.dsid)
        Keychain.setString(session.authToken, forKey: Keys.authToken)
        let loadedTeam = try await loadTeam(account: account, session: session)
        team = loadedTeam
        // Create the signing certificate right away, not at the
        // first install: the host's "import certificate from the
        // store" and this store's certificate export both read the
        // stored .p12, and until 9.0.0 it only appeared after the
        // first signing operation, so a user who had merely signed
        // in was told (wrongly) that no certificate exists.
        // Failure here must not fail the sign-in itself; signing
        // flows retry on demand.
        _ = try? await developerCertificate(session: session, team: loadedTeam)
    }

    /// Ensures the developer certificate exists in the keychain,
    /// creating it if needed. Called at launch when the account
    /// was restored from a previous sign-in (the certificate may
    /// predate the sign-in-time creation, e.g. accounts signed in
    /// on 9.0.0 or earlier). No-ops when signed out or when the
    /// .p12 is already stored.
    func ensureSigningCertificate() async {
        guard Keychain.data(forKey: Keys.certificateP12) == nil else { return }
        guard appleID != nil else { return }
        do {
            let (_, session, team) = try await ensureSession()
            _ = try await developerCertificate(session: session, team: team)
        } catch {
            // Non-fatal: install / refresh flows retry on demand.
        }
    }

    func signOut() {
        account = nil
        team = nil
        session = nil
        for key in [Keys.appleID, Keys.password, Keys.dsid, Keys.authToken, Keys.accountIdentifier, Keys.teamIdentifier, Keys.certificateP12, Keys.certificateSerial] {
            Keychain.remove(forKey: key)
        }
    }

    /// Writes the Apple ID developer certificate (.p12, empty
    /// password) to a temporary file so the user can share /
    /// back it up （吸い出し）. The certificate is created at
    /// sign-in time (and ensured at launch), so this is nil only
    /// when the user has never signed in.
    func exportDeveloperCertificate() -> URL? {
        guard let p12 = Keychain.data(forKey: Keys.certificateP12) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("StickContainerCertificate.p12")
        do {
            try p12.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Returns a live (account, session, team), re-authenticating from
    /// the stored credentials when there is no in-memory session.
    func ensureSession() async throws -> (account: ALTAccount, session: ALTAppleAPISession, team: ALTTeam) {
        if let account, let session, let team {
            return (account, session, team)
        }
        guard let appleID = Keychain.string(forKey: Keys.appleID),
              let password = Keychain.string(forKey: Keys.password) else {
            throw NSError(domain: "StickContainer", code: -2, userInfo: [NSLocalizedDescriptionKey: "Apple IDでサインインしてください"])
        }
        // Try the persisted session token first (no password prompt,
        // no 2FA in the common case).
        if let account, session == nil,
           let dsid = Keychain.string(forKey: Keys.dsid),
           let token = Keychain.string(forKey: Keys.authToken) {
            let anisetteData = try await AnisetteClient.shared.fetchAnisetteData()
            let restored = ALTAppleAPISession(dsid: dsid, authToken: token, anisetteData: anisetteData)
            if let loadedTeam = try? await loadTeam(account: account, session: restored) {
                self.session = restored
                self.team = loadedTeam
                return (account, restored, loadedTeam)
            }
        }
        try await signIn(appleID: appleID, password: password)
        guard let account, let session, let team else {
            throw NSError(domain: "StickContainer", code: -3, userInfo: [NSLocalizedDescriptionKey: "セッションを確立できませんでした"])
        }
        return (account, session, team)
    }

    private func loadTeam(account: ALTAccount, session: ALTAppleAPISession) async throws -> ALTTeam {
        let teams = try await AltAPI.fetchTeams(account: account, session: session)
        guard !teams.isEmpty else {
            throw NSError(domain: "StickContainer", code: -4, userInfo: [NSLocalizedDescriptionKey: "開発者チームが見つかりませんでした"])
        }
        let chosen: ALTTeam
        if let savedID = Keychain.string(forKey: Keys.teamIdentifier),
           let match = teams.first(where: { $0.identifier == savedID }) {
            chosen = match
        } else if let free = teams.first(where: { $0.type == .free }) {
            chosen = free
        } else {
            chosen = teams[0]
        }
        Keychain.setString(chosen.identifier, forKey: Keys.teamIdentifier)
        return chosen
    }

    /// The developer certificate for this machine: reuses the stored
    /// one while Apple still lists its serial number, otherwise
    /// creates (and stores) a new one.
    func developerCertificate(session: ALTAppleAPISession, team: ALTTeam) async throws -> ALTCertificate {
        if let p12 = Keychain.data(forKey: Keys.certificateP12),
           let serial = Keychain.string(forKey: Keys.certificateSerial),
           let certificate = ALTCertificate(p12Data: p12, password: "") {
            let registered = try await AltAPI.fetchCertificates(team: team, session: session)
            if registered.contains(where: { $0.serialNumber == serial }) {
                return certificate
            }
        }
        let machineName = "StickStore"
        let certificate = try await AltAPI.addCertificate(machineName: machineName, team: team, session: session)
        if let p12 = certificate.p12Data() {
            Keychain.set(p12, forKey: Keys.certificateP12)
            Keychain.setString(certificate.serialNumber, forKey: Keys.certificateSerial)
        }
        return certificate
    }
}
