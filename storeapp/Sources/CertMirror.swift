//
//  CertMirror.swift
//  AltContainer integrated store
//
//  File mirror of the signing-certificate material, kept in this
//  app's Library/CertMirror (physically inside the host's
//  container, next to this app's home). The keychain stays the
//  primary store; the mirror exists because on real devices the
//  host-side "import certificate from StickStore" could find
//  nothing even right after sign-in: keychain writes made from
//  this framework's execution context are not guaranteed to be
//  visible to the host's own query, and a silent SecItemAdd
//  failure was indistinguishable from success. The host import
//  falls back to these files, which it can always read because
//  it owns the container layout.
//

import Foundation

enum CertMirror {
    /// The one and only password developer-certificate .p12 data
    /// is ever written or read with, on both sides. AltSign's
    /// `ALTCertificate.p12Data()` exports with the empty
    /// password; every reader (store reuse, host login, host
    /// import from StickStore) must use this same constant
    /// instead of spelling "" (or anything else) locally, so
    /// the write path and the read path cannot drift apart —
    /// the device kept reporting "password mismatch" for a
    /// .p12 one side had written and the other side read.
    static let developerP12Password = ""

    static let developerP12Name = "signingCertificate.p12"
    static let developerSerialName = "signingCertificateSerial.txt"
    static let importedP12Name = "importedCertificate.p12"
    static let importedPasswordName = "importedCertificatePassword.txt"
    static let importedProfileName = "importedProfile.mobileprovision"

    static var directory: URL {
        // Same physical directory from the host and from the
        // store guest (see SharedAccountStorage): the host writes
        // here when it prepares a certificate itself, the store
        // reads it, and vice versa.
        SharedAccountStorage.certMirrorDirectory
    }

    private static func write(_ data: Data, as name: String) {
        let dir = directory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appendingPathComponent(name), options: .atomic)
    }

    private static func read(_ name: String) -> Data? {
        try? Data(contentsOf: directory.appendingPathComponent(name))
    }

    private static func remove(_ name: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }

    // MARK: Apple ID developer certificate

    static func syncDeveloper(p12: Data, serial: String) {
        write(p12, as: developerP12Name)
        write(Data(serial.utf8), as: developerSerialName)
    }

    static func clearDeveloper() {
        remove(developerP12Name)
        remove(developerSerialName)
    }

    static func developerP12() -> Data? {
        read(developerP12Name)
    }

    static func developerSerial() -> String? {
        read(developerSerialName).flatMap { String(data: $0, encoding: .utf8) }
    }

    // MARK: Imported (E-Sign etc.) pair

    static func syncImported(p12: Data, password: String, profile: Data) {
        write(p12, as: importedP12Name)
        write(Data(password.utf8), as: importedPasswordName)
        write(profile, as: importedProfileName)
    }

    static func clearImported() {
        remove(importedP12Name)
        remove(importedPasswordName)
        remove(importedProfileName)
    }

    static func importedP12() -> Data? {
        read(importedP12Name)
    }

    static func importedPassword() -> String? {
        read(importedPasswordName).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func importedProfile() -> Data? {
        read(importedProfileName)
    }
}
