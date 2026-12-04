//
//  BuiltInStikDebugAppInfo.swift
//  LiveContainer
//
//  AltContainerPlus (rebuild): app info for the embedded StikDebug,
//  mirroring BuiltInSideStoreAppInfo.
//

final class BuiltInStikDebugAppInfo : LCAppInfo {
    static let shared = BuiltInStikDebugAppInfo()

    private override init() {
        super.init(bundlePath: Bundle.main.bundleURL.appendingPathComponent("Frameworks/StikDebugApp.framework").path)
    }

    override func iconIsDarkIcon(_ isDarkIcon: Bool) -> UIImage! {
        if isDarkIcon {
            if let cachedIconDark {
                return cachedIconDark
            }

        } else {
            if let cachedIcon {
                return cachedIcon
            }
        }
        guard let iconCacheUrl = ensureAndGetIconCacheFolder() else {
            return nil;
        }

        let cachedIconURL : URL;
        if(isDarkIcon) {
            cachedIconURL = iconCacheUrl.appendingPathComponent("LCAppIconDark.png");
        } else {
            cachedIconURL = iconCacheUrl.appendingPathComponent("LCAppIconLight.png");
        }

        var ans: UIImage? = nil
        if(FileManager.default.fileExists(atPath: cachedIconURL.path)) {
            ans = UIImage(contentsOfFile: cachedIconURL.path)
        }

        if let ans {
            return ans
        }

        ans = UIImage.generateIcon(forBundleURL: URL(fileURLWithPath: bundlePath()), style: isDarkIcon ? .Dark : .Light, hasBorder: true)
        if let ans {
            saveCGImage(ans.cgImage, cachedIconURL)
        }

        if isDarkIcon {
            cachedIconDark = ans
        } else {
            cachedIcon = ans
        }

        return ans;
    }

    override var lastLaunched: Date!{
        get {
            return nil
        }

        set {

        }
    }

    private func ensureAndGetIconCacheFolder() -> URL? {
        let directory = LCPath.docPath
            .appendingPathComponent("StikDebug/Library/Caches", isDirectory: true)
            .appendingPathComponent("BuiltInStikDebugIconCache", isDirectory: true)
        if !FileManager.default.fileExists(atPath: directory.path) {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                return nil
            }
        }
        return directory
    }
}
