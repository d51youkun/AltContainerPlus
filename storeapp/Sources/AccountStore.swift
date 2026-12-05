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

    static func revokeCertificate(_ certificate: ALTCertificate, team: ALTTeam, session: ALTAppleAPISession) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ALTAppleAPI.shared.revoke(certificate, for: team, session: session) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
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

// MARK: - Certificate preparation state

/// Why preparing a developer certificate stopped without a
/// raw portal error being the user's problem.
enum CertificatePreparationError: LocalizedError {
    /// The only certificate registered for the team is the one
    /// this app itself was installed with (iLoader / E-Sign).
    /// It must not be revoked automatically — that would
    /// invalidate this app — so creation is blocked until the
    /// user runs the migration flow from Settings.
    case installCertificateOnly

    var errorDescription: String? {
        switch self {
        case .installCertificateOnly:
            return "インストールに使われた証明書が登録済みのため、新しい証明書を作成できません。設定の「移行する」から証明書を作り直して本体を入れ直してください。"
        }
    }
}

// MARK: - Account store

@MainActor
final class AccountStore: ObservableObject {
    @Published private(set) var account: ALTAccount?
    @Published private(set) var team: ALTTeam?
    @Published var isVerificationCodeNeeded = false
    /// Why preparing the developer certificate last failed, if it
    /// did. Surfaced in Settings: until 9.1.0 these failures were
    /// swallowed whole, so sign-in "succeeded", no .p12 was ever
    /// stored, and both refresh (error 7460) and the host-side
    /// certificate import ("no certificate") failed downstream.
    @Published private(set) var certificateError: String?
    @Published private(set) var hasDeveloperCertificate = false
    /// True when certificate creation is blocked because the
    /// team's only registered certificate is the one this app
    /// was installed with. Settings shows the migration flow
    /// instead of an error in this state.
    @Published private(set) var certificateBlockedByInstallCertificate = false
    /// How this app was installed (team / signing certificate),
    /// auto-detected from the host's embedded provisioning
    /// profile. Shown in Settings under インストール情報.
    @Published private(set) var installIdentity: InstallIdentity.Info?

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
        installIdentity = InstallIdentity.current()
        if let appleID = Keychain.string(forKey: Keys.appleID),
           let identifier = Keychain.string(forKey: Keys.accountIdentifier) {
            let restored = ALTAccount()
            restored.appleID = appleID
            restored.identifier = identifier
            account = restored
        }
        hasDeveloperCertificate = Keychain.data(forKey: Keys.certificateP12) != nil || CertMirror.developerP12() != nil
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
        // flows retry on demand. The failure is recorded and
        // shown in Settings (until 9.1.0 it vanished silently,
        // which is how sign-in could "succeed" while no usable
        // certificate was ever stored).
        do {
            _ = try await developerCertificate(session: session, team: loadedTeam)
        } catch {
            recordCertificateError(error)
        }
    }

    /// Ensures the developer certificate exists in the keychain,
    /// creating it if needed. Called at launch when the account
    /// was restored from a previous sign-in (the certificate may
    /// predate the sign-in-time creation, e.g. accounts signed in
    /// on 9.0.0 or earlier). No-ops when signed out or when the
    /// .p12 is already stored (keychain or file mirror). Failures
    /// are recorded in certificateError and shown in Settings.
    func ensureSigningCertificate() async {
        if Keychain.data(forKey: Keys.certificateP12) != nil || CertMirror.developerP12() != nil {
            hasDeveloperCertificate = true
            return
        }
        guard appleID != nil else { return }
        do {
            let (_, session, team) = try await ensureSession()
            _ = try await developerCertificate(session: session, team: team)
        } catch {
            // Non-fatal: install / refresh flows retry on demand.
            recordCertificateError(error)
        }
    }

    func signOut() {
        account = nil
        team = nil
        session = nil
        for key in [Keys.appleID, Keys.password, Keys.dsid, Keys.authToken, Keys.accountIdentifier, Keys.teamIdentifier, Keys.certificateP12, Keys.certificateSerial] {
            Keychain.remove(forKey: key)
        }
        CertMirror.clearDeveloper()
        hasDeveloperCertificate = false
        certificateError = nil
        certificateBlockedByInstallCertificate = false
    }

    /// Writes the Apple ID developer certificate (.p12, empty
    /// password) to a temporary file so the user can share /
    /// back it up （吸い出し）. The certificate is created at
    /// sign-in time (and ensured at launch), so this is nil only
    /// when the user has never signed in.
    func exportDeveloperCertificate() -> URL? {
        guard let p12 = Keychain.data(forKey: Keys.certificateP12) ?? CertMirror.developerP12() else { return nil }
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
            await refreshAnisetteDataIfStale(session)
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

    /// The anisette one-time password inside a session is
    /// time-bound: AltSign sends it (and the anisette date as
    /// X-Apple-I-Client-Time) on every developer API request
    /// and never refreshes it. A session created at sign-in
    /// therefore starts failing with portal error 1100 ("Your
    /// session has expired. Please log in.") a few minutes
    /// later — observed on device (9.3.1) when pairing setup
    /// and the IPA download sat between sign-in and the
    /// refresh's device registration, even though the user
    /// had only just signed in. Fetch fresh headers whenever
    /// the session's anisette data is more than a few seconds
    /// old; the identity is persisted, so the fresh password
    /// is for the same machine the auth token was issued to
    /// (the keychain-restore path above already relies on
    /// exactly this and works).
    private func refreshAnisetteDataIfStale(_ session: ALTAppleAPISession) async {
        guard Date().timeIntervalSince(session.anisetteData.date) > 30 else { return }
        if let fresh = try? await AnisetteClient.shared.fetchAnisetteData() {
            session.anisetteData = fresh
        }
        // On failure keep the existing data: the API call may
        // still succeed, and the signing pipeline's 1100
        // recovery re-authenticates if it does not.
    }

    /// Signs in again with the stored credentials, replacing
    /// the in-memory session. Used to recover from portal
    /// error 1100 (session expired) in the middle of an
    /// operation; asks for a 2FA code only when Apple
    /// demands one.
    func reauthenticate() async throws {
        guard let appleID = Keychain.string(forKey: Keys.appleID),
              let password = Keychain.string(forKey: Keys.password) else {
            throw NSError(domain: "StickContainer", code: -2, userInfo: [NSLocalizedDescriptionKey: "Apple IDでサインインしてください"])
        }
        session = nil
        team = nil
        try await signIn(appleID: appleID, password: password)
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
        // Reuse the stored .p12 while Apple still lists its
        // serial. The keychain is primary; the file mirror is the
        // fallback (see CertMirror).
        var storedP12 = Keychain.data(forKey: Keys.certificateP12)
        var storedSerial = Keychain.string(forKey: Keys.certificateSerial)
        if storedP12 == nil || storedSerial == nil,
           let mirroredP12 = CertMirror.developerP12(),
           let mirroredSerial = CertMirror.developerSerial() {
            storedP12 = mirroredP12
            storedSerial = mirroredSerial
            // Backfill the keychain so later reads see it too.
            Keychain.set(mirroredP12, forKey: Keys.certificateP12)
            Keychain.setString(mirroredSerial, forKey: Keys.certificateSerial)
        }
        let registered = try await AltAPI.fetchCertificates(team: team, session: session)
        if let p12 = storedP12,
           let serial = storedSerial,
           registered.contains(where: { $0.serialNumber == serial }),
           let certificate = ALTCertificate(p12Data: p12, password: "") {
            markCertificateReady()
            return certificate
        }
        // No usable local certificate. Work out how to reach one
        // WITHOUT destroying the certificate this app itself was
        // installed with (its lifeline — revoking it would
        // invalidate this app). The registered certificates fall
        // into two groups: the install certificate (protected)
        // and everything else (created by other tools/machines,
        // private keys not on this device, safe to revoke).
        let installSerials = Set((InstallIdentity.current()?.certificateSerials ?? [])
            .map { InstallIdentity.normalizedSerial($0) })
        func isInstallCertificate(_ certificate: ALTCertificate) -> Bool {
            installSerials.contains(InstallIdentity.normalizedSerial(certificate.serialNumber))
        }
        let installCertificates = registered.filter(isInstallCertificate)
        let otherCertificates = registered.filter { !isInstallCertificate($0) }

        if !otherCertificates.isEmpty {
            for existing in otherCertificates {
                try? await AltAPI.revokeCertificate(existing, team: team, session: session)
            }
        } else if !installCertificates.isEmpty {
            throw CertificatePreparationError.installCertificateOnly
        }

        do {
            return try await createCertificate(session: session, team: team)
        } catch {
            // A pending CSR (or a certificate the list above did
            // not reflect) can still block creation. Note the
            // pinned AltSign reports portal error 7460 as an
            // NSError with code 0 (ALTAppleAPIErrorUnknown) and
            // the number only inside the description text, which
            // is why the 9.2.0 fallback keyed on `code == 7460`
            // never fired on device. Detect it by content, then
            // revoke whatever is listed now — except the install
            // certificate — and retry once.
            guard Self.isCertificateExistsError(error) else {
                throw error
            }
            let nowRegistered = try await AltAPI.fetchCertificates(team: team, session: session)
            let nowOthers = nowRegistered.filter { !isInstallCertificate($0) }
            if nowOthers.isEmpty && !nowRegistered.isEmpty {
                throw CertificatePreparationError.installCertificateOnly
            }
            for existing in nowOthers {
                try? await AltAPI.revokeCertificate(existing, team: team, session: session)
            }
            return try await createCertificate(session: session, team: team)
        }
    }

    /// Creates a brand-new developer certificate and persists
    /// its .p12 (keychain + file mirror), failing loudly if the
    /// data lands nowhere.
    private func createCertificate(session: ALTAppleAPISession, team: ALTTeam) async throws -> ALTCertificate {
        let certificate = try await AltAPI.addCertificate(machineName: "StickStore", team: team, session: session)
        guard let p12 = certificate.p12Data() else {
            throw NSError(domain: "StickContainer", code: -30, userInfo: [NSLocalizedDescriptionKey: "証明書の.p12データを取得できませんでした"])
        }
        // Persist to the keychain AND the file mirror; fail loudly
        // if neither accepted the data. (Until 9.1.0 the save
        // result was ignored, so a failed save surfaced much later
        // as the host-side "no certificate" error.)
        let keychainStatus = Keychain.set(p12, forKey: Keys.certificateP12)
        Keychain.setString(certificate.serialNumber, forKey: Keys.certificateSerial)
        CertMirror.syncDeveloper(p12: p12, serial: certificate.serialNumber)
        guard keychainStatus == 0 || CertMirror.developerP12() == p12 else {
            throw NSError(domain: "StickContainer", code: -31, userInfo: [NSLocalizedDescriptionKey: "証明書の保存に失敗しました（キーチェーン status \(keychainStatus)）"])
        }
        markCertificateReady()
        return certificate
    }

    /// Revokes the certificate(s) this app was installed with.
    /// Only the migration flow calls this, after an explicit
    /// user confirmation: revoking the install certificate
    /// invalidates every app signed with it, including this one
    /// once it is relaunched — the migration reinstalls the host
    /// with the store's own certificate in the same run.
    @discardableResult
    func revokeInstallCertificates(session: ALTAppleAPISession, team: ALTTeam) async throws -> Int {
        guard let identity = InstallIdentity.current() else {
            return 0
        }
        let serials = Set(identity.certificateSerials.map { InstallIdentity.normalizedSerial($0) })
        let registered = try await AltAPI.fetchCertificates(team: team, session: session)
        var revoked = 0
        for certificate in registered where serials.contains(InstallIdentity.normalizedSerial(certificate.serialNumber)) {
            try await AltAPI.revokeCertificate(certificate, team: team, session: session)
            revoked += 1
        }
        return revoked
    }

    /// Whether an error is the portal's "a current development
    /// certificate or a pending certificate request already
    /// exists" (result code 7460). The pinned AltSign surfaces
    /// it as code 0 with the number embedded in the description,
    /// so detection has to look at the text as well as the code.
    static func isCertificateExistsError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.code == 7460 {
            return true
        }
        let description = nsError.localizedDescription
        return description.contains("7460")
            || description.contains("already have a current iOS Development certificate")
            || description.contains("pending certificate request")
    }

    /// Whether an error is the portal's "Your session has
    /// expired. Please log in." (result code 1100). Like
    /// 7460, the pinned AltSign surfaces it as code 0 with
    /// the number embedded in the description text, so
    /// detection has to look at the text. Nonisolated so the
    /// (non-main-actor) signing pipeline can call it.
    nonisolated static func isSessionExpiredError(_ error: Error) -> Bool {
        let description = (error as NSError).localizedDescription
        return description.contains("(1100)")
            || description.localizedCaseInsensitiveContains("session has expired")
    }

    private func markCertificateReady() {
        hasDeveloperCertificate = true
        certificateError = nil
        certificateBlockedByInstallCertificate = false
    }

    private func recordCertificateError(_ error: Error) {
        // The install-certificate-blocked state is not an error
        // to flash in red: Settings explains it and offers the
        // migration flow instead.
        if let preparationError = error as? CertificatePreparationError,
           preparationError == .installCertificateOnly {
            certificateBlockedByInstallCertificate = true
            certificateError = nil
            return
        }
        certificateBlockedByInstallCertificate = false
        let nsError = error as NSError
        if Self.isCertificateExistsError(nsError) {
            certificateError = "既存の開発者証明書があるため、新しい証明書を作成できませんでした。証明書インポート署名（E-Sign等のペア）を使うか、不要な証明書を失効してからお試しください。"
        } else if Self.isSessionExpiredError(nsError) {
            certificateError = "Apple IDのセッションが切れました。サインインし直してください。"
        } else {
            certificateError = "開発者証明書を用意できませんでした: \(nsError.localizedDescription)（\(nsError.code)）"
        }
    }
}
