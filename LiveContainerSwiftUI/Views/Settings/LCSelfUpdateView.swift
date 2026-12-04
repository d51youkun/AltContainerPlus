//
//  LCSelfUpdateView.swift
//  LiveContainerSwiftUI
//
//  AltContainerPlus 7.9.0: host self-update via minimuxer (the
//  SideStore approach). The builtin store cannot reliably install an
//  update over the running host (its self entry resolves through the
//  store database and failed at the install stage), so AltContainer
//  itself talks to the device's installation service through
//  minimuxer, using the pairing file it already holds and the
//  LocalDevVPN tunnel.
//
//  Scope of this version: minimuxer can only install an IPA that is
//  already signed for this device (installd validates the embedded
//  provisioning profile). Producing such an IPA on-device is not
//  possible with the current signer: ZSign signs without embedding a
//  provisioning profile or deriving entitlements from one, and
//  fetching a fresh profile for the host's bundle ID requires the
//  Apple Developer API with an Apple ID session + anisette data,
//  which only the builtin store has. So this screen installs a
//  signed IPA the user picks (e.g. exported from E-Sign / AltStore),
//  and can download the latest (unsigned) AltContainer IPA for
//  external signing.
//

import Compression
import SwiftUI
import UniformTypeIdentifiers

private enum MinimuxerBridge {
    private static var started = false

    static func pairingString() -> String? {
        guard let url = LCPairingFileSync.storedPairingFile(),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        // minimuxer parses the pairing file as a plist string;
        // normalize through PropertyListSerialization so a binary
        // plist on disk is handed over as XML.
        if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
           let xml = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
           let string = String(data: xml, encoding: .utf8) {
            return string
        }
        return String(data: data, encoding: .utf8)
    }

    static func ensureStarted() throws {
        if started && ready() {
            return
        }
        guard let pairing = pairingString() else {
            throw MinimuxerError.PairingFile
        }
        target_minimuxer_address()
        let logPath = NSTemporaryDirectory() + "minimuxer.log"
        try start(pairing, logPath)
        started = true
    }

    static func describe(_ error: Error) -> String {
        if let minimuxerError = error as? MinimuxerError {
            return describe_error(minimuxerError).toString()
        }
        return error.localizedDescription
    }
}

/// Reads the bundle identifier of the .app inside an IPA (zip) by
/// locating Payload/*.app/Info.plist in the central directory and
/// extracting just that entry. Returns nil when parsing fails.
private func ipaBundleIdentifier(_ data: Data) -> String? {
    func u16(_ offset: Int) -> Int {
        Int(data[offset]) | (Int(data[offset + 1]) << 8)
    }
    func u32(_ offset: Int) -> Int {
        Int(data[offset]) | (Int(data[offset + 1]) << 8) | (Int(data[offset + 2]) << 16) | (Int(data[offset + 3]) << 24)
    }
    // End of central directory record (search the tail, incl. comment).
    var eocd = -1
    let scanStart = max(0, data.count - 65557)
    var i = data.count - 22
    while i >= scanStart {
        if u32(i) == 0x06054b50 {
            eocd = i
            break
        }
        i -= 1
    }
    guard eocd >= 0 else { return nil }
    let entryCount = u16(eocd + 10)
    var offset = u32(eocd + 16)
    var infoPlist: (localHeader: Int, method: Int, compressedSize: Int)? = nil
    for _ in 0..<entryCount {
        guard offset + 46 <= data.count, u32(offset) == 0x02014b50 else { return nil }
        let method = u16(offset + 10)
        let compressedSize = u32(offset + 20)
        let nameLength = u16(offset + 28)
        let extraLength = u16(offset + 30)
        let commentLength = u16(offset + 32)
        let localHeader = u32(offset + 42)
        let nameData = data.subdata(in: (offset + 46)..<(offset + 46 + nameLength))
        let name = String(data: nameData, encoding: .utf8) ?? ""
        if name.hasPrefix("Payload/") && name.hasSuffix(".app/Info.plist")
            && name.components(separatedBy: "/").count == 3 {
            infoPlist = (localHeader, method, compressedSize)
            break
        }
        offset += 46 + nameLength + extraLength + commentLength
    }
    guard let entry = infoPlist else { return nil }
    let lh = entry.localHeader
    guard lh + 30 <= data.count, u32(lh) == 0x04034b50 else { return nil }
    let dataStart = lh + 30 + u16(lh + 26) + u16(lh + 28)
    guard dataStart + entry.compressedSize <= data.count else { return nil }
    let raw = data.subdata(in: dataStart..<(dataStart + entry.compressedSize))
    let plistData: Data?
    if entry.method == 0 {
        plistData = raw
    } else if entry.method == 8 {
        // Info.plist entries are small; cap the inflated size.
        let capacity = 1 << 20
        var inflated = Data(count: capacity)
        let written = inflated.withUnsafeMutableBytes { dst -> Int in
            raw.withUnsafeBytes { src -> Int in
                guard let dstPtr = dst.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let srcPtr = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return 0
                }
                return compression_decode_buffer(dstPtr, capacity, srcPtr, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        plistData = written > 0 ? inflated.prefix(written) : nil
    } else {
        plistData = nil
    }
    guard let plistData,
          let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
          let dict = plist as? [String: Any] else {
        return nil
    }
    return dict["CFBundleIdentifier"] as? String
}

struct LCSelfUpdateView: View {
    @State private var pairingOK: Bool?
    @State private var connectionOK: Bool?
    @State private var deviceUDID: String?
    @State private var logLines: [String] = []
    @State private var busy = false
    @State private var showImporter = false

    private static let sourceURL = URL(string: "https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/apps_altcontainerplus.json")!

    var body: some View {
        Form {
            Section {
                Text("lc.selfUpdate.intro".loc)
                    .font(.callout)
            }
            Section {
                statusRow("lc.selfUpdate.pairing".loc, state: pairingOK)
                statusRow("lc.selfUpdate.connection".loc, state: connectionOK)
                if let deviceUDID {
                    HStack {
                        Text("UDID")
                        Spacer()
                        Text(deviceUDID)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Button {
                    checkPrerequisites()
                } label: {
                    Text("lc.selfUpdate.recheck".loc)
                }
                .disabled(busy)
            } header: {
                Text("lc.selfUpdate.prereq".loc)
            }
            Section {
                Button {
                    showImporter = true
                } label: {
                    Text("lc.selfUpdate.pickSigned".loc)
                }
                .disabled(busy)
                Button {
                    downloadLatest()
                } label: {
                    Text("lc.selfUpdate.downloadLatest".loc)
                }
                .disabled(busy)
            } header: {
                Text("lc.selfUpdate.install".loc)
            } footer: {
                Text("lc.selfUpdate.signingNote".loc)
            }
            if !logLines.isEmpty {
                Section {
                    ScrollView {
                        Text(logLines.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 260)
                } header: {
                    Text("lc.selfUpdate.log".loc)
                }
            }
        }
        .navigationTitle("lc.selfUpdate.title".loc)
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .item],
                      allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                installPickedIPA(url)
            }
        }
        .onAppear {
            checkPrerequisites()
        }
    }

    private func statusRow(_ title: String, state: Bool?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let state {
                Image(systemName: state ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(state ? .green : .red)
            } else {
                ProgressView()
            }
        }
    }

    private func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.timeStyle = .medium
        logLines.append("[\(formatter.string(from: Date()))] \(message)")
    }

    private func checkPrerequisites() {
        LCPairingFileSync.importFromGuests()
        pairingOK = LCPairingFileSync.storedPairingFile() != nil
        guard pairingOK == true else {
            connectionOK = false
            return
        }
        connectionOK = nil
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            var connected = false
            var udid: String? = nil
            do {
                try MinimuxerBridge.ensureStarted()
                connected = test_device_connection()
                udid = fetch_udid()?.toString()
            } catch {
                connected = false
            }
            DispatchQueue.main.async {
                connectionOK = connected
                deviceUDID = udid
                busy = false
            }
        }
    }

    private func installPickedIPA(_ url: URL) {
        busy = true
        appendLog("lc.selfUpdate.logReading".loc)
        DispatchQueue.global(qos: .userInitiated).async {
            func fail(_ message: String) {
                DispatchQueue.main.async {
                    appendLog(message)
                    busy = false
                }
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                fail("lc.selfUpdate.logReadFailed".loc)
                return
            }
            let bundleID = ipaBundleIdentifier(data) ?? Bundle.main.bundleIdentifier ?? ""
            DispatchQueue.main.async {
                appendLog("lc.selfUpdate.logTarget".localizeWithFormat(bundleID, ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)))
            }
            do {
                try MinimuxerBridge.ensureStarted()
            } catch {
                fail("lc.selfUpdate.logStartFailed".loc + ": " + MinimuxerBridge.describe(error))
                return
            }
            do {
                DispatchQueue.main.async { appendLog("lc.selfUpdate.logUploading".loc) }
                try data.withUnsafeBytes { buffer in
                    try yeet_app_afc(bundleID, buffer.bindMemory(to: UInt8.self))
                }
                if bundleID == Bundle.main.bundleIdentifier {
                    DispatchQueue.main.async { appendLog("lc.selfUpdate.logSelfWarning".loc) }
                }
                DispatchQueue.main.async { appendLog("lc.selfUpdate.logInstalling".loc) }
                try install_ipa(bundleID)
                DispatchQueue.main.async {
                    appendLog("lc.selfUpdate.logDone".loc)
                    busy = false
                }
            } catch {
                fail("lc.selfUpdate.logInstallFailed".loc + ": " + MinimuxerBridge.describe(error))
            }
        }
    }

    private func downloadLatest() {
        busy = true
        appendLog("lc.selfUpdate.logFetchingSource".loc)
        Task {
            defer { busy = false }
            do {
                let (sourceData, _) = try await URLSession.shared.data(from: Self.sourceURL)
                guard let root = try JSONSerialization.jsonObject(with: sourceData) as? [String: Any],
                      let apps = root["apps"] as? [[String: Any]],
                      let app = apps.first,
                      let versions = app["versions"] as? [[String: Any]],
                      let latest = versions.first,
                      let version = latest["version"] as? String,
                      let downloadURLString = latest["downloadURL"] as? String,
                      let downloadURL = URL(string: downloadURLString) else {
                    appendLog("lc.selfUpdate.logSourceParseFailed".loc)
                    return
                }
                appendLog("lc.selfUpdate.logDownloading".localizeWithFormat(version))
                let (ipaData, _) = try await URLSession.shared.data(from: downloadURL)
                let dir = LCPath.docPath.appendingPathComponent("SelfUpdate", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let file = dir.appendingPathComponent("AltContainer-\(version).ipa")
                try ipaData.write(to: file, options: .atomic)
                appendLog("lc.selfUpdate.logDownloaded".localizeWithFormat(file.lastPathComponent))
                appendLog("lc.selfUpdate.logUnsignedNote".loc)
            } catch {
                appendLog("lc.selfUpdate.logDownloadFailed".loc + ": " + error.localizedDescription)
            }
        }
    }
}
