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
            return true
        } catch {
            return false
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
