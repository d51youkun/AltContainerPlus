//
//  SettingsStore.swift
//  AltContainer integrated store
//
//  UserDefaults-backed settings: device target (LocalDevVPN tunnel),
//  anisette server preference and the UI accent color. Blue is the
//  default accent, per the product requirement.
//

import Foundation
import SwiftUI

enum SettingsStore {
    static let targetIPKey = "targetDeviceIP"
    static let remotePairingPortKey = "TunnelRemotePairingPort"
    static let anisetteServerKey = "preferredAnisetteServerURL"
    static let accentKey = "accentColorName"

    /// The device's address inside the LocalDevVPN tunnel.
    static var targetIP: String {
        let stored = UserDefaults.standard.string(forKey: targetIPKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (stored?.isEmpty == false) ? stored! : "10.7.0.1"
    }

    static var preferredAnisetteServer: URL? {
        get { UserDefaults.standard.string(forKey: anisetteServerKey).flatMap { URL(string: $0) } }
        set { UserDefaults.standard.set(newValue?.absoluteString, forKey: anisetteServerKey) }
    }

    static var accentName: String {
        get { UserDefaults.standard.string(forKey: accentKey) ?? "ブルー" }
        set { UserDefaults.standard.set(newValue, forKey: accentKey) }
    }

    static let accentChoices: [(name: String, color: Color)] = [
        ("ブルー", Color(red: 0.05, green: 0.38, blue: 0.85)),
        ("インディゴ", Color(red: 0.30, green: 0.30, blue: 0.80)),
        ("ティール", Color(red: 0.0, green: 0.55, blue: 0.60)),
        ("パープル", Color(red: 0.50, green: 0.25, blue: 0.80)),
        ("グリーン", Color(red: 0.15, green: 0.60, blue: 0.30)),
    ]

    static var accentColor: Color {
        accentChoices.first(where: { $0.name == accentName })?.color ?? accentChoices[0].color
    }
}
