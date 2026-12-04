//
//  LCPairingFileSync.swift
//  LiveContainerSwiftUI
//
//  AltContainerPlus (rebuild): AltContainer holds the JIT pairing file
//  itself and shares it with the built-in store and the embedded
//  StikDebug.
//
//  The pairing file lives in AltContainer's own storage (the Documents
//  "ペアリングファイル" folder). When the user imports a new file, or a
//  newer one is found inside a guest app, the stored file is placed
//  into:
//   - the built-in store's HOME (Documents/SideStore/Documents), using
//     the file names and defaults keys the store's PairingFileManager
//     expects, and
//   - the embedded StikDebug's HOME (Documents/StikDebug), whose
//     PairingFileStore imports Documents/pairingFile.plist on launch.
//

import Foundation
import UniformTypeIdentifiers

extension UserDefaults {
    /// Whether the embedded StikDebug framework is part of this build.
    static func stikDebugExist() -> Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundlePath + "/Frameworks/StikDebugApp.framework")
    }
}

enum LCPairingFileSync {
    static let stikDebugBundleId = "com.stik.stikdebug"

    static var supportedContentTypes: [UTType] {
        var types = ["mobiledevicepairing", "mobiledevicepair", "plist", "xml"].compactMap { UTType(filenameExtension: $0) }
        types.append(contentsOf: [.propertyList, .xml])
        return types
    }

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

    /// Copies the newest pairing file found in any guest app's container
    /// (or in the built-in apps' HOMEs) into AltContainer's own storage.
    /// Returns true when a new file was imported.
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
        // Same for the built-in store's HOME (Documents/SideStore): a
        // pairing file imported inside the store should flow back here.
        if UserDefaults.sideStoreExist() {
            let storeDocs = LCPath.docPath.appendingPathComponent("SideStore/Documents", isDirectory: true)
            if let items = try? FileManager.default.contentsOfDirectory(at: storeDocs, includingPropertiesForKeys: nil) {
                for file in items where file.lastPathComponent.lowercased().contains("pairing") && !file.hasDirectoryPath {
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
            placeIntoBuiltinStore()
            placeIntoBuiltinStikDebug()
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
    /// stamped as the newest and pinned: placement into the built-in
    /// store applies a pinned file even when the store already holds a
    /// file with a newer modification date.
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
            placeIntoBuiltinStore()
            placeIntoBuiltinStikDebug()
            return true
        } catch {
            return false
        }
    }

    /// Places AltContainer's stored pairing file into the built-in
    /// store's HOME, under the file name its PairingFileManager reads
    /// (PairingFile_RemoteRP.plist for RemotePairing records,
    /// PairingFile_Lockdown.plist for lockdown records), and records
    /// the active protocol in the store's preferences so the store
    /// treats the pairing as set up. A pinned (explicitly imported)
    /// file always wins; otherwise a newer file already inside the
    /// store is kept.
    static func placeIntoBuiltinStore() {
        guard UserDefaults.sideStoreExist(),
              let stored = storedPairingFile(),
              let data = try? Data(contentsOf: stored),
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
            return
        }
        let fileName: String
        let protocolName: String
        if plist["private_key"] != nil && plist["public_key"] != nil {
            fileName = "PairingFile_RemoteRP.plist"
            protocolName = "rppairing"
        } else if plist["HostID"] != nil || plist["WiFiMACAddress"] != nil || plist["UDID"] != nil {
            fileName = "PairingFile_Lockdown.plist"
            protocolName = "lockdown"
        } else {
            return
        }
        let fm = FileManager.default
        let storeDocs = LCPath.docPath.appendingPathComponent("SideStore/Documents", isDirectory: true)
        let dest = storeDocs.appendingPathComponent(fileName)
        let storedDate = modificationDate(of: stored)
        let pinnedName = LCUtils.appGroupUserDefault.string(forKey: "ACPPairingFilePinnedName")
        let isPinned = pinnedName != nil && pinnedName == stored.lastPathComponent
        if fm.fileExists(atPath: dest.path) {
            if let existing = try? Data(contentsOf: dest), existing == data {
                if isPinned {
                    LCUtils.appGroupUserDefault.removeObject(forKey: "ACPPairingFilePinnedName")
                }
                seedBuiltinStoreDefaults(protocolName: protocolName)
                return
            }
            if !isPinned && modificationDate(of: dest) >= storedDate {
                seedBuiltinStoreDefaults(protocolName: protocolName)
                return
            }
        }
        do {
            try fm.createDirectory(at: storeDocs, withIntermediateDirectories: true)
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.copyItem(at: stored, to: dest)
            try? fm.setAttributes([.modificationDate: isPinned ? Date() : storedDate], ofItemAtPath: dest.path)
            if isPinned {
                LCUtils.appGroupUserDefault.removeObject(forKey: "ACPPairingFilePinnedName")
            }
            seedBuiltinStoreDefaults(protocolName: protocolName)
        } catch {
            // Best effort only; the store can still import the file itself.
        }
    }

    /// Records the pairing protocol in the built-in store's own
    /// preferences (its HOME's Library/Preferences), matching the keys
    /// its PairingFileManager reads via UserDefaults.
    private static func seedBuiltinStoreDefaults(protocolName: String) {
        let prefsDir = LCPath.docPath.appendingPathComponent("SideStore/Library/Preferences", isDirectory: true)
        let prefsURL = prefsDir.appendingPathComponent("com.SideStore.SideStore.plist")
        var dict: [String: Any] = [:]
        if let data = try? Data(contentsOf: prefsURL),
           let existing = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] {
            dict = existing
        }
        dict["activePairingProtocol"] = protocolName
        dict["preferredPairingProtocol"] = protocolName
        dict["isPairingReset"] = false
        do {
            try FileManager.default.createDirectory(at: prefsDir, withIntermediateDirectories: true)
            let out = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try out.write(to: prefsURL)
        } catch {
            // Best effort only.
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
