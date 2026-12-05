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
    static let anisetteServerManualKey = "preferredAnisetteServerIsManual"
    static let anisetteAlignmentKey = "anisettePriorityAlignedWithSideStore"
    static let accentKey = "accentColorName"

    /// The device's address inside the LocalDevVPN tunnel.
    /// Stored in SharedAccountStorage (9.5.2) so the
    /// host-side recovery — which runs this machinery from
    /// the host process, where UserDefaults.standard is the
    /// host's defaults, not the store guest's — reaches the
    /// same address. The legacy UserDefaults value is read
    /// once as a fallback and migrated on write.
    static var targetIP: String {
        get {
            if let stored = SharedAccountStorage.load().targetDeviceIP?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !stored.isEmpty {
                return stored
            }
            let legacy = UserDefaults.standard.string(forKey: targetIPKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (legacy?.isEmpty == false) ? legacy! : "10.7.0.1"
        }
        set {
            SharedAccountStorage.update { $0.targetDeviceIP = newValue }
            UserDefaults.standard.set(newValue, forKey: targetIPKey)
        }
    }

    /// Manual RemotePairing port override (empty = Bonjour
    /// discovery with the 49152 fallback). Shared for the
    /// same reason as targetIP.
    static var remotePairingPortOverride: String {
        get {
            if let stored = SharedAccountStorage.load().remotePairingPort {
                return stored
            }
            return UserDefaults.standard.string(forKey: remotePairingPortKey) ?? ""
        }
        set {
            SharedAccountStorage.update { $0.remotePairingPort = newValue }
            UserDefaults.standard.set(newValue, forKey: remotePairingPortKey)
        }
    }

    /// Last Bonjour-resolved RemotePairing port (9.5.4),
    /// shared so the host-side recovery can connect without
    /// browsing Bonjour from the host process. Cleared when
    /// a tunnel attempt with the cached port fails, so the
    /// next attempt re-discovers.
    static var cachedRemotePairingPort: UInt16? {
        get {
            guard let value = SharedAccountStorage.load().cachedRemotePairingPort,
                  value > 0, value <= Int(UInt16.max) else {
                return nil
            }
            return UInt16(value)
        }
        set {
            SharedAccountStorage.update { $0.cachedRemotePairingPort = newValue.map(Int.init) }
        }
    }

    // The anisette preference lives in SharedAccountStorage so
    // the host and the store agree on it (and on the anisette
    // identity). The UserDefaults keys are only read once, to
    // migrate a preference saved by 9.3.x.
    static var preferredAnisetteServer: URL? {
        get {
            if let stored = SharedAccountStorage.load().preferredAnisetteServer {
                return URL(string: stored)
            }
            if let legacy = UserDefaults.standard.string(forKey: anisetteServerKey) {
                SharedAccountStorage.update { $0.preferredAnisetteServer = legacy }
                return URL(string: legacy)
            }
            return nil
        }
        set {
            SharedAccountStorage.update { $0.preferredAnisetteServer = newValue?.absoluteString }
            UserDefaults.standard.set(newValue?.absoluteString, forKey: anisetteServerKey)
        }
    }

    /// True only when the user typed the custom server URL in
    /// Settings themselves. Auto-remembered servers (the
    /// pre-9.3.3 behaviour) do not count.
    static var anisetteServerIsManual: Bool {
        get {
            let state = SharedAccountStorage.load()
            if state.anisetteServerIsManual { return true }
            return UserDefaults.standard.bool(forKey: anisetteServerManualKey)
        }
        set {
            SharedAccountStorage.update { $0.anisetteServerIsManual = newValue }
            UserDefaults.standard.set(newValue, forKey: anisetteServerManualKey)
        }
    }

    /// One-time alignment (9.3.3): until 9.3.2 the first
    /// anisette server that answered was remembered forever,
    /// which pinned the device to ani.jkcoxson.com. The user
    /// asked for SideStore's priority instead, so drop the
    /// auto-remembered preference once and let the fixed
    /// SideStore order take over. A custom server entered
    /// from now on is flagged manual and kept.
    static func alignAnisettePriorityWithSideStoreOnce() {
        AnisettePreferences.alignWithSideStoreOnce()
    }

    static var accentName: String {
        get { UserDefaults.standard.string(forKey: accentKey) ?? "ブルー" }
        set { UserDefaults.standard.set(newValue, forKey: accentKey) }
    }

    /// Accent choices with a brightened dark-mode variant each.
    /// The light variants are deep, saturated colors that read
    /// well on white but go muddy on dark surfaces (9.4.8 device
    /// report: tab bar / refresh button barely visible in dark
    /// mode), so the accent resolves per color scheme.
    static let accentChoices: [(name: String, light: Color, dark: Color)] = [
        ("ブルー", Color(red: 0.05, green: 0.38, blue: 0.85), Color(red: 0.35, green: 0.62, blue: 1.0)),
        ("インディゴ", Color(red: 0.30, green: 0.30, blue: 0.80), Color(red: 0.58, green: 0.58, blue: 1.0)),
        ("ティール", Color(red: 0.0, green: 0.55, blue: 0.60), Color(red: 0.20, green: 0.85, blue: 0.85)),
        ("パープル", Color(red: 0.50, green: 0.25, blue: 0.80), Color(red: 0.78, green: 0.52, blue: 1.0)),
        ("グリーン", Color(red: 0.15, green: 0.60, blue: 0.30), Color(red: 0.38, green: 0.88, blue: 0.52)),
    ]

    static var accentColor: Color {
        let choice = accentChoices.first(where: { $0.name == accentName }) ?? accentChoices[0]
        return Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(choice.dark)
                : UIColor(choice.light)
        })
    }
}
