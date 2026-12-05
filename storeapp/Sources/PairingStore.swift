//
//  PairingStore.swift
//  AltContainer integrated store
//
//  Locates the device pairing file. AltContainer (the host) seeds it
//  into this app's Documents before launch; the user can also import
//  one here. Both the RemotePairing format (LL Pair / idevice) and the
//  classic lockdown format are accepted, matching the host's check.
//

import Foundation

enum PairingError: LocalizedError {
    case notFound
    case invalidFile

    var errorDescription: String? {
        switch self {
        case .notFound:
            return "ペアリングファイルが見つかりません。StickContainerの設定で取り込むか、このアプリの設定から読み込んでください。"
        case .invalidFile:
            return "ペアリングファイルとして認識できませんでした。"
        }
    }
}

enum PairingStore {
    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// File names checked, in order. The host seeds the first two.
    private static let candidateNames = [
        "pairingFile.plist",
        "rp_pairing_file.plist",
    ]

    static func pairingFileURL() -> URL? {
        let fm = FileManager.default
        for name in candidateNames {
            let url = documentsURL.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) {
                return url
            }
        }
        // Any other plist whose name mentions "pairing".
        if let items = try? fm.contentsOfDirectory(at: documentsURL, includingPropertiesForKeys: nil) {
            if let found = items.first(where: {
                $0.lastPathComponent.lowercased().contains("pairing") && !$0.hasDirectoryPath
            }) {
                return found
            }
        }
        // Fall back to a container-wide search: the host keeps
        // the canonical copy in its own Documents (the
        // "ペアリングファイル" folder) and the embedded
        // StikDebug keeps one in its HOME. The host seeds this
        // app's Documents before launch, but that seeding only
        // runs on specific triggers; searching the whole
        // container (this app runs inside the host process, so
        // the files are readable) makes the lookup independent
        // of whether seeding happened.
        return containerWidePairingFile()
    }

    /// Searches locations elsewhere in the host's container
    /// for a valid pairing record and returns the newest one.
    private static func containerWidePairingFile() -> URL? {
        let fm = FileManager.default
        // This app's HOME is its Documents folder's parent.
        let ownHome = documentsURL.deletingLastPathComponent()
        var directories: [URL] = [
            // StikDebug-style canonical location inside our own HOME.
            ownHome.appendingPathComponent("Library/Application Support/Pairing", isDirectory: true),
        ]
        // Our HOME is <container>/Documents/Store, so the host's
        // Documents is two levels up from our Documents folder.
        // Only trust that layout when the folder really is the
        // store slot's.
        if ownHome.lastPathComponent == "Store" {
            let hostDocs = ownHome.deletingLastPathComponent()
            directories += [
                hostDocs.appendingPathComponent("ペアリングファイル", isDirectory: true),
                hostDocs.appendingPathComponent("StikDebug/Documents", isDirectory: true),
                hostDocs.appendingPathComponent("StikDebug/Library/Application Support/Pairing", isDirectory: true),
                hostDocs,
            ]
        }
        var best: (url: URL, date: Date)?
        for directory in directories {
            guard let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else {
                continue
            }
            for item in items where !item.hasDirectoryPath {
                let name = item.lastPathComponent.lowercased()
                guard name.contains("pairing") || directory.lastPathComponent == "Pairing" else {
                    continue
                }
                guard isPairingRecord(at: item) else {
                    continue
                }
                let date = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if best == nil || date > best!.date {
                    best = (item, date)
                }
            }
        }
        return best?.url
    }

    static func requirePairingFileURL() throws -> URL {
        guard let url = pairingFileURL() else {
            throw PairingError.notFound
        }
        return url
    }

    /// Whether the file looks like a pairing record (same rule as the
    /// host's LCPairingFileSync.isPairingRecord).
    static func isPairingRecord(at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = plist as? [String: Any] else {
            return false
        }
        if let pub = dict["public_key"] as? Data, pub.count == 32,
           let priv = dict["private_key"] as? Data, priv.count == 32 {
            return true
        }
        if dict["HostPrivateKey"] is Data, dict["DeviceCertificate"] is Data {
            return true
        }
        return false
    }

    /// Imports a user-picked pairing file into Documents under the
    /// canonical name.
    @discardableResult
    static func importPairingFile(from url: URL) throws -> URL {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard isPairingRecord(at: url) else {
            throw PairingError.invalidFile
        }
        let dest = documentsURL.appendingPathComponent("pairingFile.plist")
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try fm.copyItem(at: url, to: dest)
        return dest
    }
}
