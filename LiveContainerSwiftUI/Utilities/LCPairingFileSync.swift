//
//  LCPairingFileSync.swift
//  LiveContainerSwiftUI
//
//  AltContainerPlus: syncs the JIT pairing file between guest apps
//  (StikDebug) and AltContainer itself.
//
//  StikDebug stores its pairing file (e.g. rp_pairing_file.plist) inside its
//  own data container. When the user comes back to AltContainer, the newest
//  pairing file found in any guest container is copied into AltContainer's
//  own storage (Documents pairing folder), and is also placed back into
//  the StikDebug guest's Documents so StikDebug can enable JIT immediately
//  on the next launch.
//

import Foundation
import Security

enum LCPairingFileSync {
    static let stikDebugBundleId = "com.stik.stikdebug"

    private static var storeDirectory: URL {
        LCPath.docPath.appendingPathComponent("ペアリングファイル", isDirectory: true)
    }

    private static func migrateIfNeeded() {
        let fm = FileManager.default
        let old = LCPath.docPath.appendingPathComponent("AltContainerPairing", isDirectory: true)
        guard fm.fileExists(atPath: old.path) else { return }
        try? fm.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
        if let items = try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) {
            for item in items {
                let dest = storeDirectory.appendingPathComponent(item.lastPathComponent)
                if !fm.fileExists(atPath: dest.path) {
                    try? fm.moveItem(at: item, to: dest)
                }
            }
        }
        try? fm.removeItem(at: old)
    }

    private static func modificationDate(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// The pairing file AltContainer currently holds, if any.
    static func storedPairingFile() -> URL? {
        migrateIfNeeded()
        guard let items = try? FileManager.default.contentsOfDirectory(at: storeDirectory, includingPropertiesForKeys: nil) else {
            return nil
        }
        return items
            .filter { $0.lastPathComponent.lowercased().contains("pairing") && !$0.hasDirectoryPath }
            .max(by: { modificationDate(of: $0) < modificationDate(of: $1) })
    }

    private static func pairingFiles(in containerURL: URL) -> [URL] {
        let fm = FileManager.default
        var dirs: [URL] = []
        for sub in ["Documents", "Library", ""] {
            dirs.append(sub.isEmpty ? containerURL : containerURL.appendingPathComponent(sub))
        }
        // One level of subfolders inside Documents, plus the fake
        // app-group folders, in case the guest keeps the file there.
        for base in ["Documents", "AppGroup"] {
            let baseURL = containerURL.appendingPathComponent(base)
            if let subs = try? fm.contentsOfDirectory(at: baseURL, includingPropertiesForKeys: nil) {
                dirs += subs.filter { $0.hasDirectoryPath }
            }
        }
        var results: [URL] = []
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
                continue
            }
            for item in items where item.lastPathComponent.lowercased().contains("pairing") && !item.hasDirectoryPath {
                results.append(item)
            }
        }
        return results
    }

    /// Copies the newest pairing file found in any guest app's container into
    /// AltContainer's own storage. Returns true when a new file was imported.
    @discardableResult
    static func importFromGuests() -> Bool {
        migrateIfNeeded()
        var newest: (url: URL, date: Date)? = nil
        // The embedded StikDebug is not a guest app, so its HOME
        // (Documents/StikDebug) is not covered by the loop below; scan
        // the locations its PairingFileStore uses explicitly.
        if UserDefaults.stikDebugExist() {
            let builtinHome = LCPath.docPath.appendingPathComponent("StikDebug", isDirectory: true)
            for relative in ["Documents/pairingFile.plist",
                             "Documents/rp_pairing_file.plist",
                             "Library/Application Support/Pairing/pairingFile.plist",
                             "Library/Application Support/Pairing/rp_pairing_file.plist"] {
                let file = builtinHome.appendingPathComponent(relative)
                if FileManager.default.fileExists(atPath: file.path) {
                    let date = modificationDate(of: file)
                    if newest == nil || date > newest!.date {
                        newest = (file, date)
                    }
                }
            }
        }
        for model in DataManager.shared.model.apps + DataManager.shared.model.hiddenApps {
            for container in model.appInfo.containers {
                for file in pairingFiles(in: container.containerURL) {
                    let date = modificationDate(of: file)
                    if newest == nil || date > newest!.date {
                        newest = (file, date)
                    }
                }
            }
        }
        guard let found = newest else {
            return false
        }
        if let stored = storedPairingFile(),
           stored.lastPathComponent == found.url.lastPathComponent,
           modificationDate(of: stored) >= found.date {
            return false
        }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
            let dest = storeDirectory.appendingPathComponent(found.url.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.copyItem(at: found.url, to: dest)
            // Keep the source mtime so the "is newer" check stays meaningful.
            try? fm.setAttributes([.modificationDate: found.date], ofItemAtPath: dest.path)
            LCUtils.appGroupUserDefault.set(Date().timeIntervalSince1970, forKey: "ACPPairingFileImportedAt")
            LCUtils.appGroupUserDefault.set(dest.lastPathComponent, forKey: "ACPPairingFileName")
            placeIntoBuiltinStoreKeychain()
            return true
        } catch {
            return false
        }
    }

    /// Whether the file at `url` is a pairing record, in either the
    /// RemotePairing format (LL Pair, idevice, pymobiledevice3) or the
    /// classic lockdown format. Used to avoid importing arbitrary plists
    /// that merely happen to be shared to AltContainer.
    static func isPairingRecord(at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = plist as? [String: Any] else {
            return false
        }
        // RemotePairing record: a 32-byte Ed25519 public/private key pair.
        if let pub = dict["public_key"] as? Data, pub.count == 32,
           let priv = dict["private_key"] as? Data, priv.count == 32 {
            return true
        }
        // Classic lockdown pairing record.
        if dict["HostPrivateKey"] is Data, dict["DeviceCertificate"] is Data {
            return true
        }
        return false
    }

    /// Imports a pairing record the user explicitly handed to AltContainer
    /// (created by LL Pair or a similar tool, via the share sheet / Files,
    /// or the upload button in Settings) into the pairing folder.
    ///
    /// An explicit import is the user's chosen pairing file, so it is
    /// stamped as the newest and pinned: the builtin store's keychain sync
    /// (SSSeedPairingFileSync) applies a pinned file even when the keychain
    /// item carries a newer modification date, which makes the uploaded
    /// file the one used for the store's Remote AltServer pairing.
    /// Returns true when the file was imported.
    @discardableResult
    static func importPairingFile(from url: URL) -> Bool {
        guard isPairingRecord(at: url) else {
            return false
        }
        migrateIfNeeded()
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
            // storedPairingFile() only finds files whose name mentions
            // "pairing"; normalize the name when the source does not.
            var name = url.lastPathComponent
            if !name.lowercased().contains("pairing") {
                name = "pairing-" + name
            }
            let dest = storeDirectory.appendingPathComponent(name)
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.copyItem(at: url, to: dest)
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: dest.path)
            LCUtils.appGroupUserDefault.set(Date().timeIntervalSince1970, forKey: "ACPPairingFileImportedAt")
            LCUtils.appGroupUserDefault.set(name, forKey: "ACPPairingFileName")
            LCUtils.appGroupUserDefault.set(name, forKey: "ACPPairingFilePinnedName")
            placeIntoBuiltinStoreKeychain()
            return true
        } catch {
            return false
        }
    }

    /// Writes AltContainer's stored pairing file directly into the
    /// builtin store's keychain item (service
    /// "com.rileytestut.AltStore.Local", account "devicePairingFile"),
    /// so the file is placed the moment it is imported instead of only
    /// when the store next launches. The store runs in this same app
    /// (same keychain access groups), and its launch-time seed
    /// (SSSeedPairingFileSync) remains as a backstop that keeps the
    /// newest/pinned file applied. This is the pairing file AltStore
    /// uses for its on-device (Remote AltServer) connections.
    static func placeIntoBuiltinStoreKeychain() {
        guard UserDefaults.sideStoreExist(),
              let stored = storedPairingFile(),
              let data = try? Data(contentsOf: stored) else {
            return
        }
        // Mirror the store-side seed's acceptance rule (a plist carrying
        // a lockdown UDID or an RP-pairing private_key).
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = plist as? [String: Any],
              dict["UDID"] != nil || dict["private_key"] != nil else {
            return
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.rileytestut.AltStore.Local",
            kSecAttrAccount as String: "devicePairingFile",
        ]
        // Same protection as the store-side seed: never clobber a newer
        // keychain item (e.g. a pairing the store created itself) with an
        // older stored file. A pinned (explicitly imported) file always
        // wins, and clears the pin once applied.
        let pinnedName = LCUtils.appGroupUserDefault.string(forKey: "ACPPairingFilePinnedName")
        let isPinned = pinnedName != nil && pinnedName == stored.lastPathComponent
        var readQuery = query
        readQuery[kSecReturnData as String] = true
        readQuery[kSecReturnAttributes as String] = true
        readQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        if SecItemCopyMatching(readQuery as CFDictionary, &item) == errSecSuccess,
           let itemDict = item as? [String: Any] {
            if let existing = itemDict[kSecValueData as String] as? Data, existing == data {
                if isPinned {
                    LCUtils.appGroupUserDefault.removeObject(forKey: "ACPPairingFilePinnedName")
                }
                return
            }
            if !isPinned,
               let modified = itemDict[kSecAttrModificationDate as String] as? Date,
               modificationDate(of: stored) <= modified {
                return
            }
        }
        let update: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
        if isPinned {
            LCUtils.appGroupUserDefault.removeObject(forKey: "ACPPairingFilePinnedName")
        }
    }

    /// Places AltContainer's stored pairing file into the embedded
    /// StikDebug's HOME (Documents/StikDebug). StikDebug's
    /// PairingFileStore imports Documents/pairingFile.plist into its
    /// canonical location (Library/Application Support/Pairing/) on
    /// launch, so dropping the file there is enough. Skipped when the
    /// embedded copy is already at least as new.
    static func placeIntoBuiltinStikDebug() {
        guard UserDefaults.stikDebugExist(), let stored = storedPairingFile() else {
            return
        }
        let fm = FileManager.default
        let home = LCPath.docPath.appendingPathComponent("StikDebug", isDirectory: true)
        let storedDate = modificationDate(of: stored)
        for relative in ["Documents/pairingFile.plist",
                         "Library/Application Support/Pairing/pairingFile.plist"] {
            let existing = home.appendingPathComponent(relative)
            if fm.fileExists(atPath: existing.path), modificationDate(of: existing) >= storedDate {
                return
            }
        }
        let docs = home.appendingPathComponent("Documents", isDirectory: true)
        let dest = docs.appendingPathComponent("pairingFile.plist")
        do {
            try fm.createDirectory(at: docs, withIntermediateDirectories: true)
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.copyItem(at: stored, to: dest)
            // Keep the source mtime so the "is newer" check stays meaningful.
            try? fm.setAttributes([.modificationDate: storedDate], ofItemAtPath: dest.path)
        } catch {
            // Best effort only; StikDebug can still pair on its own.
        }
    }

    /// Places AltContainer's stored pairing file into the StikDebug guest's
    /// Documents (only where it is missing), so StikDebug can use it right away.
    static func placeIntoStikDebug() {
        guard let stored = storedPairingFile() else {
            return
        }
        let fm = FileManager.default
        for model in DataManager.shared.model.apps + DataManager.shared.model.hiddenApps
        where model.bundleIdentifier == stikDebugBundleId {
            for container in model.appInfo.containers {
                let docs = container.containerURL.appendingPathComponent("Documents")
                let dest = docs.appendingPathComponent(stored.lastPathComponent)
                if fm.fileExists(atPath: dest.path) {
                    continue
                }
                try? fm.createDirectory(at: docs, withIntermediateDirectories: true)
                try? fm.copyItem(at: stored, to: dest)
            }
        }
    }
}
