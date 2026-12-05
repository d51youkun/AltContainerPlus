//
//  ImportedCertificateStore.swift
//  AltContainer integrated store
//
//  Certificate-import signing (StikStore-style): the user imports a
//  .p12 and a .mobileprovision; apps are then signed with that pair
//  and installed without an Apple ID. Both files are kept in the
//  keychain / Documents of this app only.
//

import Foundation

@MainActor
final class ImportedCertificateStore: ObservableObject {
    @Published private(set) var hasCertificate = false
    @Published private(set) var profileName: String?
    @Published private(set) var profileBundleIdentifier: String?
    @Published private(set) var profileExpirationDate: Date?

    private enum Keys {
        static let p12 = "importedCertificateP12"
        static let p12Password = "importedCertificatePassword"
        static let profile = "importedProvisioningProfile"
    }

    init() {
        reload()
    }

    func reload() {
        // Keychain first, file mirror as fallback (see CertMirror).
        hasCertificate = (Keychain.data(forKey: Keys.p12) ?? CertMirror.importedP12()) != nil
            && (Keychain.data(forKey: Keys.profile) ?? CertMirror.importedProfile()) != nil
        if let profileData = Keychain.data(forKey: Keys.profile) ?? CertMirror.importedProfile(),
           let profile = ALTProvisioningProfile(data: profileData) {
            profileName = profile.name
            profileBundleIdentifier = profile.bundleIdentifier
            profileExpirationDate = profile.expirationDate
        } else {
            profileName = nil
            profileBundleIdentifier = nil
            profileExpirationDate = nil
        }
    }

    func importCertificate(p12URL: URL, password: String, profileURL: URL) throws {
        let p12Data = try readSecurityScoped(p12URL)
        let profileData = try readSecurityScoped(profileURL)
        guard ALTCertificate(p12Data: p12Data, password: password) != nil else {
            throw NSError(domain: "StickContainer", code: -10, userInfo: [NSLocalizedDescriptionKey: ".p12を開けませんでした。パスワードを確認してください。"])
        }
        guard ALTProvisioningProfile(data: profileData) != nil else {
            throw NSError(domain: "StickContainer", code: -11, userInfo: [NSLocalizedDescriptionKey: ".mobileprovisionを読み込めませんでした。"])
        }
        Keychain.set(p12Data, forKey: Keys.p12)
        Keychain.setString(password, forKey: Keys.p12Password)
        Keychain.set(profileData, forKey: Keys.profile)
        CertMirror.syncImported(p12: p12Data, password: password, profile: profileData)
        reload()
    }

    func removeAll() {
        Keychain.remove(forKey: Keys.p12)
        Keychain.remove(forKey: Keys.p12Password)
        Keychain.remove(forKey: Keys.profile)
        CertMirror.clearImported()
        reload()
    }

    /// Writes the stored pair to temporary files so the user can
    /// share / back them up （吸い出し）. Returns the file URLs
    /// (.p12 first, then .mobileprovision).
    func exportFiles() -> [URL] {
        var urls: [URL] = []
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CertificateExport", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let p12 = Keychain.data(forKey: Keys.p12) ?? CertMirror.importedP12() {
            let url = dir.appendingPathComponent("certificate.p12")
            if (try? p12.write(to: url, options: .atomic)) != nil { urls.append(url) }
        }
        if let profile = Keychain.data(forKey: Keys.profile) ?? CertMirror.importedProfile() {
            let url = dir.appendingPathComponent("profile.mobileprovision")
            if (try? profile.write(to: url, options: .atomic)) != nil { urls.append(url) }
        }
        return urls
    }

    /// The (certificate, profile) pair for signing, if imported.
    /// Each piece falls back to the file mirror when the keychain
    /// copy is missing (see CertMirror).
    nonisolated func signingPair() -> (certificate: ALTCertificate, profile: ALTProvisioningProfile)? {
        guard let p12 = Keychain.data(forKey: Keys.p12) ?? CertMirror.importedP12(),
              let password = Keychain.string(forKey: Keys.p12Password) ?? CertMirror.importedPassword(),
              let certificate = ALTCertificate(p12Data: p12, password: password),
              let profileData = Keychain.data(forKey: Keys.profile) ?? CertMirror.importedProfile(),
              let profile = ALTProvisioningProfile(data: profileData) else {
            return nil
        }
        return (certificate, profile)
    }

    private func readSecurityScoped(_ url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try Data(contentsOf: url)
    }
}
