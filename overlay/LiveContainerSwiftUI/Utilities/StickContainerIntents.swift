//
//  StickContainerIntents.swift
//  LiveContainer
//
//  StickContainer (rebuild): App Intents for the Shortcuts app.
//
//  "Refresh all apps" drops a request file into the integrated
//  store's inbox, opens the store, and waits for the store to
//  write back a result file. The store performs the actual work
//  (waiting for the VPN tunnel, then re-signing and reinstalling
//  every app it manages) because the signing machinery lives
//  there; this intent is the trigger and the progress window.
//

import AppIntents
import Foundation

enum ACPStoreBridge {
    static var inboxURL: URL {
        LCPath.docPath.appendingPathComponent("Store/Documents/Inbox", isDirectory: true)
    }

    static var refreshRequestURL: URL {
        inboxURL.appendingPathComponent("refresh-all.request")
    }

    static var refreshResultURL: URL {
        inboxURL.appendingPathComponent("refresh-all.result")
    }

    static func requestRefreshAll() {
        let fm = FileManager.default
        try? fm.createDirectory(at: inboxURL, withIntermediateDirectories: true)
        try? fm.removeItem(at: refreshResultURL)
        let stamp = ISO8601DateFormatter().string(from: Date())
        try? stamp.write(to: refreshRequestURL, atomically: true, encoding: .utf8)
    }

    /// Polls for the store's result file. Returns its summary
    /// message, or nil on timeout (the store may still be working;
    /// its own screen shows the live progress).
    static func waitForRefreshResult(timeout: TimeInterval) async -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let data = try? Data(contentsOf: refreshResultURL),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let message = object["message"] as? String {
                return message
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        return nil
    }
}

@available(iOS 16.0, *)
struct RefreshAllAppsIntent: AppIntent {
    static var title: LocalizedStringResource = "すべてのアプリをリフレッシュ"
    static var description = IntentDescription("内蔵ストア（StickContainer）で、ストア経由でインストールしたアプリをすべて再署名して再インストールします。VPN（LocalDevVPNなど）の接続とペアリングファイルが必要です。")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        ACPStoreBridge.requestRefreshAll()
        LCUtils.openStore()
        _ = await ACPStoreBridge.waitForRefreshResult(timeout: 480)
        return .result()
    }
}

@available(iOS 16.0, *)
struct StickContainerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RefreshAllAppsIntent(),
            phrases: [
                "\(.applicationName)でアプリをリフレッシュ",
                "\(.applicationName)で全アプリを更新"
            ],
            shortTitle: "全アプリをリフレッシュ",
            systemImageName: "arrow.clockwise.circle"
        )
    }
}
