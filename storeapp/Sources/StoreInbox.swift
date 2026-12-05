//
//  StoreInbox.swift
//  StickContainer integrated store
//
//  The host talks to this store through the Documents/Inbox
//  folder of the store's data container:
//   - an .ipa file means "show the install screen for this"
//     (used by the host's multi-container flow, which packs a
//     StickContainer2/3 IPA and hands it over here);
//   - a "refresh-all.request" file (written by the host's App
//     Intent) means "refresh every app you manage and write the
//     outcome to refresh-all.result", which the intent polls.
//

import Foundation

enum StoreInbox {
    static var inboxURL: URL {
        // storeHome-based (9.5.2) so this resolves to the
        // same physical folder from the host process (where
        // documentDirectory is the host's Documents) as from
        // the store guest. The host's App Intent already
        // writes to Documents/Store/Documents/Inbox.
        SharedAccountStorage.storeHome
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    static var refreshRequestURL: URL { inboxURL.appendingPathComponent("refresh-all.request") }
    static var refreshResultURL: URL { inboxURL.appendingPathComponent("refresh-all.result") }

    static func pendingRefreshRequest() -> Bool {
        FileManager.default.fileExists(atPath: refreshRequestURL.path)
    }

    static func consumeRefreshRequest() {
        try? FileManager.default.removeItem(at: refreshRequestURL)
    }

    static func writeRefreshResult(succeeded: Int, failed: Int, total: Int) {
        let message: String
        if total == 0 {
            message = "リフレッシュ対象のアプリがありません。"
        } else if failed == 0 {
            message = "\(total)件のアプリをリフレッシュしました。"
        } else {
            message = "\(succeeded)件リフレッシュ、\(failed)件失敗しました。"
        }
        let payload: [String: Any] = [
            "succeeded": succeeded,
            "failed": failed,
            "total": total,
            "message": message,
            "finishedAt": ISO8601DateFormatter().string(from: Date())
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            try? data.write(to: refreshResultURL, options: .atomic)
        }
    }

    static func pendingIPA() -> URL? {
        guard let items = try? FileManager.default.contentsOfDirectory(at: inboxURL, includingPropertiesForKeys: nil) else {
            return nil
        }
        return items.first { $0.pathExtension.lowercased() == "ipa" }
    }

    /// Moves a pending IPA out of the inbox into a staging file
    /// the install flow can consume without racing the deletion.
    static func takePendingIPA() -> URL? {
        guard let ipa = pendingIPA() else { return nil }
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("InboxHandoff-\(ipa.lastPathComponent)")
        try? FileManager.default.removeItem(at: staging)
        do {
            try FileManager.default.moveItem(at: ipa, to: staging)
            return staging
        } catch {
            return nil
        }
    }
}

@MainActor
enum StoreInboxRunner {
    /// Single-flight guard (9.4.9): the App-level .task, the
    /// scenePhase handler and MyAppsView's .task can all call
    /// run() at launch. Without this, two runs could consume
    /// the same inbox hand-off concurrently. MainActor-isolated,
    /// and the flag is set synchronously before the first await,
    /// so re-entrant calls reliably no-op.
    private static var isRunning = false

    /// Handles a pending refresh-all request first, then a
    /// pending IPA hand-off. Safe to call repeatedly: it no-ops
    /// while the coordinator is busy or another run is active.
    static func run(coordinator: InstallCoordinator, accountStore: AccountStore, importedStore: ImportedCertificateStore) async {
        guard !isRunning, !coordinator.isWorking else { return }
        isRunning = true
        defer { isRunning = false }
        LaunchDiagnostics.step("受信トレイ処理")
        if StoreInbox.pendingRefreshRequest() {
            StoreInbox.consumeRefreshRequest()
            let result = await coordinator.refreshAll(accountStore: accountStore, importedStore: importedStore)
            StoreInbox.writeRefreshResult(succeeded: result.succeeded, failed: result.failed, total: result.total)
            if result.total > 0 {
                if result.failed == 0 {
                    coordinator.completionMessage = "\(result.total)件のアプリをリフレッシュしました。"
                } else if coordinator.errorMessage == nil {
                    // Keep a more specific message set by the
                    // refresh itself (e.g. the pairing-file
                    // guidance from the connection wait).
                    coordinator.errorMessage = "\(result.succeeded)件リフレッシュ、\(result.failed)件失敗しました。失敗したアプリは「マイアプリ」から個別にリフレッシュしてください。"
                }
            }
        }
        if let staging = StoreInbox.takePendingIPA() {
            coordinator.prepareFromLocalIPA(staging)
        }
    }
}
