//
//  AppIconExtractor.swift
//  StickContainer integrated store
//
//  My Apps shows real icons for the apps this store manages:
//  their original IPAs are cached for refresh, and the icon is
//  extracted from the cached IPA (loose PNGs referenced by the
//  app's Info.plist). Apps installed by other means have no icon
//  source available on the device and keep the placeholder.
//

import Foundation
import UIKit
import ZIPFoundation

enum ManagedAppIcon {
    private static var memoryCache: [String: UIImage] = [:]
    private static let lock = NSLock()

    static func loadIcon(bundleID: String) async -> UIImage? {
        lock.lock()
        let cached = memoryCache[bundleID]
        lock.unlock()
        if let cached { return cached }
        let image = await Task.detached(priority: .utility) {
            extract(bundleID: bundleID)
        }.value
        if let image {
            lock.lock()
            memoryCache[bundleID] = image
            lock.unlock()
        }
        return image
    }

    private static func diskCacheURL(bundleID: String) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = caches.appendingPathComponent("ManagedAppIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(bundleID).png")
    }

    private static func extract(bundleID: String) -> UIImage? {
        let diskURL = diskCacheURL(bundleID: bundleID)
        if let data = try? Data(contentsOf: diskURL), let image = UIImage(data: data) {
            return image
        }
        guard let record = RefreshRegistry.records().first(where: { $0.bundleID == bundleID }) else {
            return nil
        }
        let ipaURL = RefreshRegistry.cacheDirectory.appendingPathComponent(record.cachedIPAName)
        guard let archive = try? Archive(url: ipaURL, accessMode: .read) else { return nil }

        guard let plistEntry = archive.first(where: {
            $0.path.hasPrefix("Payload/") && $0.path.hasSuffix(".app/Info.plist")
        }) else { return nil }
        let appDir = String(plistEntry.path.dropLast("Info.plist".count))
        guard let plistData = entryData(archive: archive, entry: plistEntry),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            return nil
        }

        // Icon file names declared by the app, best resolution first.
        var candidates: [String] = []
        if let icons = plist["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String] {
            for base in files.reversed() {
                candidates.append("\(base)@3x.png")
                candidates.append("\(base)@2x.png")
                candidates.append("\(base).png")
            }
        }
        if let iconFiles = plist["CFBundleIconFiles"] as? [String] {
            for base in iconFiles.reversed() {
                candidates.append("\(base)@3x.png")
                candidates.append("\(base)@2x.png")
                candidates.append("\(base).png")
            }
        }

        var iconEntry: Entry?
        for name in candidates {
            if let entry = archive[appDir + name] {
                iconEntry = entry
                break
            }
        }
        if iconEntry == nil {
            // Fallback: the largest loose AppIcon PNG in the bundle
            // (apps whose icons live only in Assets.car have none).
            iconEntry = archive
                .filter { $0.path.hasPrefix(appDir) && $0.path.contains("AppIcon") && $0.path.hasSuffix(".png") }
                .max { $0.uncompressedSize < $1.uncompressedSize }
        }
        guard let iconEntry, let data = entryData(archive: archive, entry: iconEntry),
              let image = UIImage(data: data) else {
            return nil
        }
        try? data.write(to: diskURL, options: .atomic)
        return image
    }

    private static func entryData(archive: Archive, entry: Entry) -> Data? {
        var data = Data()
        do {
            _ = try archive.extract(entry) { chunk in
                data.append(chunk)
            }
        } catch {
            return nil
        }
        return data
    }
}
