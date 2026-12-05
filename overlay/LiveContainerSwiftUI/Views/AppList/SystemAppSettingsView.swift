//
//  SystemAppSettingsView.swift
//  StickContainer host (overlay)
//
//  Settings / adjustment screen for the built-in system apps
//  (StickStore / StikDebug), plus the home-screen helpers shared
//  with the app list's long-press menu (9.4.0).
//
//  Guest apps get "Add to Home Screen" and per-app settings from
//  the banner long-press menu. The system apps are not banners,
//  so until 9.3.3 they had neither. Their launch names are the
//  fixed "builtinStore" / "builtinStikDebug" identifiers the
//  launch URL handler understands — LCAppInfo's web-clip
//  generator would use the framework folder name instead, which
//  does not launch anything, so the profile is built here.
//
//  The regular LCAppSettingsView is not reused: it persists
//  toggles into LCAppInfo.plist inside the app bundle (read-only
//  for a built-in framework, so nothing would stick) and offers
//  container / move / force-sign actions that must not run on a
//  system app. This screen only exposes actions that are safe
//  and effective for a built-in app.
//

import SwiftUI
import UIKit

enum SystemAppHomeScreen {
    static func launchURL(launchName: String) -> String {
        "livecontainer://livecontainer-launch?bundle-name=\(launchName)"
    }

    static func copyLaunchURL(launchName: String) {
        UIPasteboard.general.string = launchURL(launchName: launchName)
    }

    static func copyIcon(appInfo: LCAppInfo, style: GeneratedIconStyle) {
        if let icon = appInfo.generateLiveContainerWrappedIcon(with: style) {
            UIPasteboard.general.image = icon
        }
    }

    /// Web-clip configuration profile that puts the system app
    /// on the home screen, mirroring LCAppInfo's guest profile
    /// but with the built-in launch name and a unique profile
    /// identity so it coexists with guest clips.
    static func webClipProfileData(
        appInfo: LCAppInfo,
        name: String,
        launchName: String,
        bundleID: String,
        style: GeneratedIconStyle
    ) -> Data? {
        guard let icon = appInfo.generateLiveContainerWrappedIcon(with: style),
              let iconData = icon.pngData() else {
            return nil
        }
        let payload: [String: Any] = [
            "FullScreen": true,
            "Icon": iconData,
            "IgnoreManifestScope": true,
            "IsRemovable": true,
            "Label": name,
            "PayloadDescription": "Web Clip for launching \(name) in StickContainer",
            "PayloadDisplayName": name,
            "PayloadIdentifier": "\(bundleID).webclip",
            "PayloadType": "com.apple.webClip.managed",
            "PayloadUUID": UUID().uuidString,
            "PayloadVersion": 1,
            "Precomposed": false,
            "PayloadOrganization": "StickContainer",
            "URL": launchURL(launchName: launchName),
        ]
        let profile: [String: Any] = [
            "ConsentText": [
                "default": "This profile installs a web clip which opens \(name) in StickContainer"
            ],
            "PayloadContent": [payload],
            "PayloadDescription": "Web Clip for launching \(name) in StickContainer",
            "PayloadDisplayName": name,
            "PayloadIdentifier": "\(bundleID).webclip",
            "PayloadOrganization": "StickContainer",
            "PayloadRemovalDisallowed": false,
            "PayloadType": "Configuration",
            "PayloadUUID": UUID().uuidString,
            "PayloadVersion": 1,
        ]
        return try? PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }
}

struct SystemAppSettingsView: View {
    let name: String
    let bundleID: String
    let launchName: String
    /// Folder under the host Documents that is this app's HOME.
    let homeFolderName: String
    let isStore: Bool
    let appInfo: LCAppInfo
    let openAction: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var safariURL = URL(string: "https://example.com")!
    @State private var safariOpened = false
    @State private var message: String?

    private var iconStyle: GeneratedIconStyle {
        colorScheme == .dark ? .Dark : .Light
    }

    private var storeLaunchStateText: String {
        switch LaunchDiagnostics.previousLaunchState() {
        case .unknown:
            return "記録なし"
        case .completed:
            return "正常に起動完了"
        case .interrupted(let step):
            return "「\(step)」で終了"
        }
    }

    private var storeLaunchStateColor: Color {
        switch LaunchDiagnostics.previousLaunchState() {
        case .unknown:
            return .secondary
        case .completed:
            return .green
        case .interrupted:
            return .red
        }
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    if let icon = appInfo.iconIsDarkIcon(colorScheme == .dark) {
                        Image(uiImage: icon)
                            .resizable()
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.headline)
                        Text(bundleID)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("バージョン \(appInfo.version() ?? "")")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    openAction()
                } label: {
                    Label("開く", systemImage: "play.fill")
                }
                if isStore {
                    // Last-launch state from the store's
                    // breadcrumb log (9.5.2), readable here
                    // even when the store dies seconds after
                    // opening and never shows it itself.
                    HStack {
                        Text("前回起動")
                        Spacer()
                        Text(storeLaunchStateText)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(storeLaunchStateColor)
                            .multilineTextAlignment(.trailing)
                    }
                    if case .interrupted = LaunchDiagnostics.previousLaunchState() {
                        Text("前回は途中で終了しました。次回起動時はセーフモード（自動処理を止めた状態）で開きます。証明書不一致が疑われる場合は、設定のApple ID画面にある「復旧」から現在の証明書で本体を入れ直してください。")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
            } header: {
                Text("システムアプリ")
            }
            .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))

            Section {
                Button {
                    createHomeScreenClip()
                } label: {
                    Label("ホーム画面に追加（アイコンを作成）", systemImage: "plus.app")
                }
                Button {
                    SystemAppHomeScreen.copyLaunchURL(launchName: launchName)
                    message = "起動URLをコピーしました。ショートカットアプリの「URLを開く」に貼ると、ホーム画面から起動できます。"
                } label: {
                    Label("起動URLをコピー", systemImage: "link")
                }
                Button {
                    SystemAppHomeScreen.copyIcon(appInfo: appInfo, style: iconStyle)
                    message = "アイコンをコピーしました。"
                } label: {
                    Label("アイコンをコピー", systemImage: "photo")
                }
                if let message {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("ホーム画面")
            } footer: {
                Text("「ホーム画面に追加」は構成プロファイルを開きます。インストールすると、ホーム画面に\(name)のアイコンが追加され、タップで直接起動します。")
                    .font(.subheadline)
            }
            .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))

            Section {
                Button {
                    openDataFolder()
                } label: {
                    Label("データフォルダを開く", systemImage: "folder")
                }
                if isStore {
                    NavigationLink {
                        HostAccountSettingsView()
                    } label: {
                        Label("Apple IDと証明書", systemImage: "person.crop.circle")
                    }
                }
            } header: {
                Text("調整")
            } footer: {
                if isStore {
                    Text("アカウント・App IDの管理はStickStore内の「アカウント」タブでもできます。アカウントは本体とStickStoreで共有されます。")
                } else {
                    Text("ペアリングファイルは本体・StickStoreと共有されます。JITの有効化はStikDebug内から行います。")
                }
            }
            .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
        }
        // Text-overlap mitigation (9.5.2/9.5.4/9.5.5): no
        // implicit animations on form content changes, opaque
        // grouped row backgrounds per Section (container-level
        // listRowBackground never reached the rows), and an
        // opaque scroll background so the previous screen
        // does not show through during transitions.
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
        .transaction { transaction in
            transaction.animation = nil
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $safariOpened) {
            SafariView(url: $safariURL)
        }
    }

    private func createHomeScreenClip() {
        guard let data = SystemAppHomeScreen.webClipProfileData(
            appInfo: appInfo,
            name: name,
            launchName: launchName,
            bundleID: bundleID,
            style: iconStyle
        ) else {
            message = "アイコンを作成できませんでした。"
            return
        }
        if let url = URL(string: "data:application/x-apple-aspen-config;base64,\(data.base64EncodedString())") {
            safariURL = url
            safariOpened = true
        }
    }

    private func openDataFolder() {
        let path = LCPath.docPath.appendingPathComponent(homeFolderName, isDirectory: true).path
        if let url = URL(string: "shareddocuments://\(path)") {
            UIApplication.shared.open(url)
        }
    }
}

