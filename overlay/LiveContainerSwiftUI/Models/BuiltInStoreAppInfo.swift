//
//  BuiltInStoreAppInfo.swift
//  LiveContainer
//
//  StickContainer (rebuild): app info for the embedded Store,
//  mirroring BuiltInSideStoreAppInfo.
//

/// Pre-launch guard for the StickStore row (9.5.2). In
/// the certificate-mismatch state the store guest dies
/// seconds after opening with no explanation; if the
/// death is code-signature verification, no guest code
/// runs long enough to explain anything. The host knows
/// both facts before launch — profile certificate vs.
/// current certificate serial, and the store's last
/// launch breadcrumb — so it warns explicitly instead of
/// letting the store vanish silently. Launching anyway
/// remains possible (safe mode may keep it up).
enum StickStoreLaunchGuard {
    /// Warning text to show before opening StickStore, or
    /// nil when there is nothing to warn about.
    static var warningMessage: String? {
        if certificateMismatch {
            return "本体のプロファイル証明書と現在の証明書が一致していません。この状態ではStickStoreが起動直後に終了することがあります。\n\n設定 → Apple ID の「復旧」から、現在の証明書で本体を入れ直すことをおすすめします。"
        }
        if case .interrupted(let step) = LaunchDiagnostics.previousLaunchState() {
            return "前回のStickStore起動は「\(step)」の途中で終了しました。今回はセーフモード（自動処理を止めた状態）で起動します。"
        }
        return nil
    }

    /// Whether the current developer certificate differs
    /// from the certificate the host's embedded profile
    /// was issued for (same-team replacement state).
    static var certificateMismatch: Bool {
        guard let serial = CertMirror.developerSerial(),
              let identity = InstallIdentity.current(),
              !identity.certificateSerials.isEmpty else {
            return false
        }
        let normalized = InstallIdentity.normalizedSerial(serial)
        return !identity.certificateSerials.contains {
            InstallIdentity.normalizedSerial($0) == normalized
        }
    }
}

final class BuiltInStoreAppInfo : LCAppInfo {
    static let shared = BuiltInStoreAppInfo()

    private override init() {
        super.init(bundlePath: Bundle.main.bundleURL.appendingPathComponent("Frameworks/StoreApp.framework").path)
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
            .appendingPathComponent("Store/Library/Caches", isDirectory: true)
            .appendingPathComponent("BuiltInStoreIconCache", isDirectory: true)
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
