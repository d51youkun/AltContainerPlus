//
//  LiveContainerSwiftUIApp.swift
//  LiveContainer
//
//  Created by s s on 2025/5/16.
//
import SwiftUI

@main
struct LiveContainerSwiftUIApp : SwiftUI.App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    init() {
        // AltContainerPlus fast launch: when the app was cold-launched from a
        // home-screen bookmark / shortcut (livecontainer-launch URL), the
        // delegate recorded the target bundle. Load ONLY that app's model
        // synchronously so the deep-link handler can start it immediately --
        // close to a natively installed app's launch -- then load the full
        // workspace in the background and merge it in.
        var priorityBundle: String? = nil
        if let bundle = UserDefaults.standard.string(forKey: "ACPPendingLaunchBundle"),
           Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "ACPPendingLaunchAt") < 30 {
            priorityBundle = bundle
        }
        UserDefaults.standard.removeObject(forKey: "ACPPendingLaunchBundle")
        UserDefaults.standard.removeObject(forKey: "ACPPendingLaunchAt")
        // Shortcuts (LaunchAppIntent) and the ShareExtension cannot use the
        // launch-options channel; they mirror the target into the App Group
        // defaults instead. LCBootstrap consumes the LCLaunchExtension keys
        // before this init runs, so only this mirror survives until here.
        if priorityBundle == nil,
           let mirrored = LCUtils.appGroupUserDefault.string(forKey: "ACPPendingLaunchBundle"),
           mirrored != "builtinSideStore",
           Date().timeIntervalSince1970 - LCUtils.appGroupUserDefault.double(forKey: "ACPPendingLaunchAt") < 30 {
            priorityBundle = mirrored
        }
        LCUtils.appGroupUserDefault.removeObject(forKey: "ACPPendingLaunchBundle")
        LCUtils.appGroupUserDefault.removeObject(forKey: "ACPPendingLaunchAt")

        // AltContainerPlus: keep cold start fast -- stale export cleanup
        // enumerates the whole tmp directory and never blocks the first frame.
        DispatchQueue.global(qos: .utility).async {
            cleanupStaleExportArtifacts(fileManager: FileManager())
        }

        let load = Self.loadWorkspace(onlyBundle: priorityBundle)
        DataManager.shared.model.apps = load.apps
        DataManager.shared.model.arm32EmuApps = load.arm32EmuApps
        DataManager.shared.model.hiddenApps = load.hiddenApps
        DataManager.shared.model.appDataFolderNames = load.appDataFolderNames
        DataManager.shared.model.tweakFolderNames = load.tweakFolderNames
        DataManager.shared.model.syncSharedGuestURLIndex()
        LCPath.reconcileBackupPolicy()

        if priorityBundle != nil && load.priorityFound {
            UserDefaults.standard.set(false, forKey: "ACPWorkspaceLoadCompleted")
            Task.detached(priority: .userInitiated) {
                let full = Self.loadWorkspace(onlyBundle: nil)
                await MainActor.run {
                    let model = DataManager.shared.model
                    // Reuse the already-created priority model instance so any
                    // launch state attached to it is not lost.
                    func merged(_ fullList: [LCAppModel], _ current: [LCAppModel]) -> [LCAppModel] {
                        fullList.map { fresh in
                            current.first(where: {
                                $0.appInfo.relativeBundlePath == fresh.appInfo.relativeBundlePath
                                    && $0.appInfo.isShared == fresh.appInfo.isShared
                            }) ?? fresh
                        }
                    }
                    model.apps = merged(full.apps, model.apps)
                    model.arm32EmuApps = merged(full.arm32EmuApps, model.arm32EmuApps)
                    model.hiddenApps = merged(full.hiddenApps, model.hiddenApps)
                    model.appDataFolderNames = full.appDataFolderNames
                    model.tweakFolderNames = full.tweakFolderNames
                    model.syncSharedGuestURLIndex()
                    UserDefaults.standard.set(true, forKey: "ACPWorkspaceLoadCompleted")
                }
            }
        } else {
            UserDefaults.standard.set(true, forKey: "ACPWorkspaceLoadCompleted")
        }
    }

    struct WorkspaceLoad {
        var apps: [LCAppModel] = []
        var arm32EmuApps: [LCAppModel] = []
        var hiddenApps: [LCAppModel] = []
        var appDataFolderNames: [String] = []
        var tweakFolderNames: [String] = []
        var priorityFound = false
    }

    // Loads app models from the private and shared bundle folders. When
    // `onlyBundle` is set, only that bundle's model is built (fast launch).
    static func loadWorkspace(onlyBundle: String?) -> WorkspaceLoad {
        let fm = FileManager()
        var result = WorkspaceLoad()

        do {
            // load apps
            try fm.createDirectory(at: LCPath.bundlePath, withIntermediateDirectories: true)
            let appDirs = try fm.contentsOfDirectory(atPath: LCPath.bundlePath.path)
            for appDir in appDirs {
                if !appDir.hasSuffix(".app") {
                    continue
                }
                if let onlyBundle, appDir != onlyBundle {
                    continue
                }
                let newApp = LCAppInfo(bundlePath: "\(LCPath.bundlePath.path)/\(appDir)")!
                newApp.relativeBundlePath = appDir
                newApp.isShared = false
                let model = LCAppModel(appInfo: newApp)
                if newApp.isHidden {
                    result.hiddenApps.append(model)
                } else {
                    result.apps.append(LCAppModel(appInfo: newApp))
                }
                if newApp.is32bitEmulator {
                    result.arm32EmuApps.append(model)
                }
                if onlyBundle != nil {
                    result.priorityFound = true
                }
            }
            if LCPath.lcGroupDocPath != LCPath.docPath {
                try fm.createDirectory(at: LCPath.lcGroupBundlePath, withIntermediateDirectories: true)
                let appDirsShared = try fm.contentsOfDirectory(atPath: LCPath.lcGroupBundlePath.path)
                for appDir in appDirsShared {
                    if !appDir.hasSuffix(".app") {
                        continue
                    }
                    if let onlyBundle, appDir != onlyBundle {
                        continue
                    }
                    let newApp = LCAppInfo(bundlePath: "\(LCPath.lcGroupBundlePath.path)/\(appDir)")!
                    newApp.relativeBundlePath = appDir
                    newApp.isShared = true
                    let model = LCAppModel(appInfo: newApp)
                    if newApp.isHidden {
                        result.hiddenApps.append(model)
                    } else {
                        result.apps.append(LCAppModel(appInfo: newApp))
                    }
                    if newApp.is32bitEmulator {
                        result.arm32EmuApps.append(model)
                    }
                    if onlyBundle != nil {
                        result.priorityFound = true
                    }
                }
            }
            // load document folders
            try fm.createDirectory(at: LCPath.dataPath, withIntermediateDirectories: true)
            let dataDirs = try fm.contentsOfDirectory(atPath: LCPath.dataPath.path)
            for dataDir in dataDirs {
                let dataDirUrl = LCPath.dataPath.appendingPathComponent(dataDir)
                if !dataDirUrl.hasDirectoryPath {
                    continue
                }
                result.appDataFolderNames.append(dataDir)
            }

            // load tweak folders
            try fm.createDirectory(at: LCPath.tweakPath, withIntermediateDirectories: true)
            let tweakDirs = try fm.contentsOfDirectory(atPath: LCPath.tweakPath.path)
            for tweakDir in tweakDirs {
                if tweakDir.hasPrefix(".") {
                    continue
                }
                let tweakDirUrl = LCPath.tweakPath.appendingPathComponent(tweakDir)
                if !tweakDirUrl.hasDirectoryPath {
                    continue
                }
                let folderName = tweakDir.hasSuffix(".disabled") ? String(tweakDir.dropLast(".disabled".count)) : tweakDir
                result.tweakFolderNames.append(folderName)
            }
        } catch {
            NSLog("[LC] error:\(error)")
        }
        return result
    }

    var body: some Scene {
        WindowGroup(id: "Main") {
            LCTabView()
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .environmentObject(DataManager.shared.model)
                .environmentObject(LCAppSortManager.shared)
        }
        
        if UIApplication.shared.supportsMultipleScenes, #available(iOS 16.1, *) {
            WindowGroup(id: "appView", for: String.self) { $id in
                if let id {
                    MultitaskAppWindow(id: id)
                }
            }

        }
    }
    
}

private func cleanupStaleExportArtifacts(fileManager: FileManager) {
    let exportDirectoryURL = fileManager.temporaryDirectory.appendingPathComponent("LCExports", isDirectory: true)
    if fileManager.fileExists(atPath: exportDirectoryURL.path) {
        try? fileManager.removeItem(at: exportDirectoryURL)
    }

    // Legacy staging folders used during export creation.
    let legacyPrefixes = ["LCAppExport-", "LCDataExport-", "LCBinaryExport-"]
    let tempRoot = fileManager.temporaryDirectory
    guard let tempItems = try? fileManager.contentsOfDirectory(
        at: tempRoot,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    ) else {
        return
    }

    for itemURL in tempItems {
        let name = itemURL.lastPathComponent
        if legacyPrefixes.contains(where: { name.hasPrefix($0) }) {
            try? fileManager.removeItem(at: itemURL)
        }
    }
}
