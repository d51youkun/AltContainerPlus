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
            return "ペアリングファイルが見つかりません。設定の「ペアリング」から、このデバイスとペアリングするか、LL Pairなどで書き出したファイルを読み込んでください。"
        case .invalidFile:
            return "ペアリングファイルとして認識できませんでした。"
        }
    }
}

enum PairingStore {
    /// The store guest's Documents, from either side
    /// (9.5.2). FileManager's documentDirectory is the
    /// guest's Documents only while running as the guest;
    /// the host-side recovery runs this code from the host
    /// process, where documentDirectory is the HOST's
    /// Documents and the seeded pairing file would not be
    /// found. storeHome resolves to the same physical
    /// directory from both sides.
    static var documentsURL: URL {
        SharedAccountStorage.storeHome
            .appendingPathComponent("Documents", isDirectory: true)
    }

    /// File names checked, in order. The host seeds the first two.
    private static let candidateNames = [
        "pairingFile.plist",
        "rp_pairing_file.plist",
    ]

    /// Where an on-device-created pairing file is stored (and the
    /// name the host's seeding uses when it places its copy here).
    static var canonicalPairingFileURL: URL {
        documentsURL.appendingPathComponent("pairingFile.plist")
    }

    static func pairingFileURL() -> URL? {
        let fm = FileManager.default
        for name in candidateNames {
            let url = documentsURL.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path), isUsablePairingFile(at: url) {
                return url
            }
        }
        // Any other plist whose name mentions "pairing".
        if let items = try? fm.contentsOfDirectory(at: documentsURL, includingPropertiesForKeys: nil) {
            if let found = items.first(where: {
                $0.lastPathComponent.lowercased().contains("pairing") && !$0.hasDirectoryPath && isUsablePairingFile(at: $0)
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

    /// Every file that could be a pairing record, in the order
    /// they should be tried: this app's Documents first (canonical
    /// names, then any "pairing"-named file), then the newest
    /// matches elsewhere in the host's container.
    static func candidateURLs() -> [URL] {
        var urls: [URL] = []
        let fm = FileManager.default
        for name in candidateNames {
            let url = documentsURL.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) {
                urls.append(url)
            }
        }
        if let items = try? fm.contentsOfDirectory(at: documentsURL, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.lowercased().contains("pairing") && !item.hasDirectoryPath && !urls.contains(item) {
                urls.append(item)
            }
        }
        for url in containerWideCandidates() where !urls.contains(url) {
            urls.append(url)
        }
        return urls
    }

    /// The first candidate the idevice library can actually parse
    /// as an RPPairing file — the only kind the tunnel can use.
    /// Lockdown-format records pass isPairingRecord but cannot
    /// build an RSD tunnel, so selection for real connections
    /// goes through this stricter check.
    static func usablePairingFileURL() -> URL? {
        candidateURLs().first { rpPairingFileParses(at: $0) }
    }

    static func requireUsablePairingFileURL() throws -> URL {
        guard let url = usablePairingFileURL() else {
            throw PairingError.notFound
        }
        return url
    }

    /// Whether the Rust idevice library can parse the file as an
    /// RPPairing file.
    static func rpPairingFileParses(at url: URL) -> Bool {
        var handle: OpaquePointer?
        let error = url.path.withCString { rp_pairing_file_read($0, &handle) }
        if let error {
            idevice_error_free(error)
            return false
        }
        guard let handle else {
            return false
        }
        rp_pairing_file_free(handle)
        return true
    }

    /// Loose usability for display purposes: a recognized pairing
    /// record in either format, or a file the RPPairing parser
    /// accepts.
    static func isUsablePairingFile(at url: URL) -> Bool {
        isPairingRecord(at: url) || rpPairingFileParses(at: url)
    }

    /// Searches locations elsewhere in the host's container
    /// for a valid pairing record and returns the newest one.
    private static func containerWidePairingFile() -> URL? {
        containerWideCandidates().first
    }

    /// All valid pairing records elsewhere in the host's
    /// container, newest first.
    private static func containerWideCandidates() -> [URL] {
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
        var matches: [(url: URL, date: Date)] = []
        for directory in directories {
            guard let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else {
                continue
            }
            for item in items where !item.hasDirectoryPath {
                let name = item.lastPathComponent.lowercased()
                guard name.contains("pairing") || directory.lastPathComponent == "Pairing" else {
                    continue
                }
                guard isUsablePairingFile(at: item) else {
                    continue
                }
                let date = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                matches.append((item, date))
            }
        }
        return matches.sorted { $0.date > $1.date }.map { $0.url }
    }

    static func requirePairingFileURL() throws -> URL {
        guard let url = pairingFileURL() else {
            throw PairingError.notFound
        }
        return url
    }

    /// A plist value as raw bytes: pairing records store their
    /// keys as Data, but some writers (the RpPairingFile format)
    /// store them as base64 strings.
    private static func keyData(_ value: Any?) -> Data? {
        if let data = value as? Data {
            return data
        }
        if let string = value as? String {
            return Data(base64Encoded: string)
        }
        return nil
    }

    /// Whether the file looks like a pairing record (same rule as the
    /// host's LCPairingFileSync.isPairingRecord, plus the
    /// base64-string key variant of the RpPairingFile format).
    static func isPairingRecord(at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = plist as? [String: Any] else {
            return false
        }
        if let pub = keyData(dict["public_key"]), pub.count == 32,
           let priv = keyData(dict["private_key"]), priv.count == 32 {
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
        guard isUsablePairingFile(at: url) else {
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
