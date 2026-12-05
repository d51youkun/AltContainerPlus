//
//  ACPJITScriptStore.swift
//  LiveContainer
//
//  StickContainer (rebuild): shared store for JIT launch scripts,
//  ported from the classic AltContainerPlus line (7.3.0).
//
//  Scripts live in the "StickContainer/JIT" folder inside the
//  host's Documents (Files > StickContainer > JIT). Scripts stored
//  by earlier versions in "JITスクリプト" or "AltContainer JIT"
//  are migrated automatically. When a user imports a JIT script
//  for one guest app
//  (app settings), a copy is saved here too; with the auto-JIT
//  setting on, launches then use the newest script automatically
//  and skip the enable-JIT confirmation sheet. On top of that,
//  LCAppModel records the script (and the JIT-needed flag) on any
//  app that has been launched with JIT once, so that app keeps
//  getting JIT on every later launch.
//

import Foundation

enum ACPJITScriptStore {
    static let autoJITKey = "ACPAutoJITOnLaunch"

    static var autoJITEnabled: Bool {
        LCUtils.appGroupUserDefault.bool(forKey: autoJITKey)
    }

    static var folderURL: URL {
        LCPath.docPath
            .appendingPathComponent("StickContainer", isDirectory: true)
            .appendingPathComponent("JIT", isDirectory: true)
    }

    private static func migrateIfNeeded() {
        let fm = FileManager.default
        for legacyName in ["JITスクリプト", "AltContainer JIT"] {
            let old = LCPath.docPath.appendingPathComponent(legacyName, isDirectory: true)
            guard fm.fileExists(atPath: old.path) else { continue }
            try? fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
            if let items = try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) {
                for item in items {
                    let dest = folderURL.appendingPathComponent(item.lastPathComponent)
                    if !fm.fileExists(atPath: dest.path) {
                        try? fm.moveItem(at: item, to: dest)
                    }
                }
            }
            try? fm.removeItem(at: old)
        }
    }

    static func saveScript(data: Data, fileName: String) {
        migrateIfNeeded()
        let fm = FileManager.default
        try? fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let name = fileName.isEmpty ? "script.js" : fileName
        try? data.write(to: folderURL.appendingPathComponent(name), options: .atomic)
    }

    private static func newestScriptURL() -> (url: URL, date: Date)? {
        migrateIfNeeded()
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        var best: (url: URL, date: Date)? = nil
        for item in items where item.pathExtension.lowercased() == "js" {
            let values = try? item.resourceValues(forKeys: [.contentModificationDateKey])
            let date = values?.contentModificationDate ?? .distantPast
            if best == nil || date > best!.date {
                best = (item, date)
            }
        }
        return best
    }

    static func newestScript() -> (name: String, base64: String, modified: Date)? {
        guard let best = newestScriptURL(), let data = try? Data(contentsOf: best.url) else {
            return nil
        }
        return (best.url.lastPathComponent, data.base64EncodedString(), best.date)
    }

    /// Name of the newest script, without reading its contents
    /// (for display in the host settings).
    static func newestScriptName() -> String? {
        newestScriptURL()?.url.lastPathComponent
    }
}
