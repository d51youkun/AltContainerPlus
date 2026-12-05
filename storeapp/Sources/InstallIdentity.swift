//
//  InstallIdentity.swift
//  StickContainer integrated store
//
//  Auto-detects how the host app (StickContainer itself) was
//  installed: reads the host's embedded.mobileprovision and
//  extracts the team and the signing certificates' serial
//  numbers. This is what "the Apple ID / certificate from
//  install time" can honestly mean on-device: the profile
//  carries the team ID and the full signing certificate, but
//  NOT the account's e-mail address and NOT the certificate's
//  private key, so the certificate itself cannot be imported
//  from the profile alone.
//
//  Two uses:
//   1. Protection: the certificate the app was installed with
//      (iLoader / E-Sign) is the app's lifeline. AccountStore
//      must never auto-revoke it to make room for a new
//      certificate — revoking it would invalidate this very
//      app. Until 9.2.0 the store kept trying to create a
//      certificate, the portal kept answering 7460, and the
//      raw English error was shown in Settings.
//   2. Migration: Settings can offer an explicit, confirmed
//      flow that revokes the install certificate, creates the
//      store's own, and reinstalls the host with it — after
//      which the whole loop (sign / refresh / host-side
//      certificate import) completes with the store's own
//      certificate.
//

import Foundation
import Security

enum InstallIdentity {
    struct Info {
        var teamIdentifiers: [String]
        var teamName: String?
        var appIDName: String?
        var applicationIdentifier: String?
        var certificateSerials: [String]
        var expirationDate: Date?
        /// The provisioning profile's `get-task-allow`
        /// entitlement, when present. JIT-less guest signing
        /// depends on the host being installed with a
        /// development profile; surfacing this makes a
        /// distribution-profile install diagnosable instead
        /// of looking like a certificate failure (9.5.1).
        var getTaskAllow: Bool?
        /// UDIDs in the profile's ProvisionedDevices
        /// (9.5.6). The host is running on one of these
        /// devices, so this is a lockdownd-free source
        /// for this device's UDID: on device (9.5.5)
        /// recovery died inside lockdownd_get_value
        /// (「UDID取得」) even though tunnel creation and
        /// lockdownd_connect_rsd had already succeeded.
        /// StikDebug never calls lockdownd at all (its
        /// JIT flow is remote_server + debug_proxy only),
        /// so that call has no known-good on-device
        /// precedent in this stack and must leave the
        /// required path.
        var provisionedDeviceIDs: [String] = []

        /// The host's on-device bundle ID: the
        /// application-identifier ("<TEAMID>.<bundle id>") minus
        /// its first component.
        var hostBundleIdentifier: String? {
            guard let applicationIdentifier,
                  let dot = applicationIdentifier.firstIndex(of: ".") else {
                return nil
            }
            return String(applicationIdentifier[applicationIdentifier.index(after: dot)...])
        }
    }

    private static var cached: Info??

    static func current() -> Info? {
        if let cached {
            return cached
        }
        let info = load()
        cached = info
        return info
    }

    /// Raw bytes of the host's embedded provisioning
    /// profile, for the host settings export (9.5.2). In
    /// the certificate-mismatch state this profile was
    /// issued for the revoked install certificate, so the
    /// export prefers a freshly fetched profile and only
    /// falls back to this when the fetch is impossible.
    static func embeddedProfileData() -> Data? {
        guard let url = profileURL() else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Normalizes a certificate serial for comparison:
    /// uppercase hex, leading zeros stripped (AltSign does the
    /// same when it computes a serial from a local certificate).
    static func normalizedSerial(_ serial: String) -> String {
        var s = serial.uppercased().filter { $0.isHexDigit }
        while s.count > 1 && s.hasPrefix("0") {
            s.removeFirst()
        }
        return s
    }

    private static func load() -> Info? {
        guard let url = profileURL(),
              let data = try? Data(contentsOf: url),
              let plist = parseEmbeddedProfile(data) else {
            return nil
        }
        var serials: [String] = []
        if let certificates = plist["DeveloperCertificates"] as? [Data] {
            for der in certificates {
                if let serial = serialNumber(ofCertificateDER: der) {
                    serials.append(serial)
                }
            }
        }
        let entitlements = plist["Entitlements"] as? [String: Any]
        return Info(
            teamIdentifiers: plist["TeamIdentifier"] as? [String] ?? [],
            teamName: plist["TeamName"] as? String,
            appIDName: plist["AppIDName"] as? String,
            applicationIdentifier: entitlements?["application-identifier"] as? String,
            certificateSerials: serials,
            expirationDate: plist["ExpirationDate"] as? Date,
            getTaskAllow: entitlements?["get-task-allow"] as? Bool,
            provisionedDeviceIDs: (plist["ProvisionedDevices"] as? [String] ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
    }

    private static func profileURL() -> URL? {
        if let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") {
            return url
        }
        // The store can run with its framework bundle as the main
        // bundle; walk up towards the host .app and check each
        // level for the profile.
        let fm = FileManager.default
        var dir = Bundle.main.bundleURL
        for _ in 0..<5 {
            let candidate = dir.appendingPathComponent("embedded.mobileprovision")
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    /// A .mobileprovision is a CMS-signed plist; the XML plist
    /// is embedded verbatim between the signature blobs.
    private static func parseEmbeddedProfile(_ data: Data) -> [String: Any]? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.count) else {
            return nil
        }
        let xml = data[start.lowerBound..<end.upperBound]
        let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil)
        return plist as? [String: Any]
    }

    private static func serialNumber(ofCertificateDER der: Data) -> String? {
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData),
              let serialCF = SecCertificateCopySerialNumberData(certificate, nil) else {
            return nil
        }
        let serialData = serialCF as Data
        let hex = serialData.map { String(format: "%02X", $0) }.joined()
        return normalizedSerial(hex)
    }
}
