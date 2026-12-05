//
//  AccountView.swift
//  StickStore (integrated store)
//
//  Account tab (9.4.0): saved Apple ID accounts with one-tap
//  switching, plus the signed-in team's App ID list (confirm /
//  delete). Accounts are shared with the StickContainer host
//  through SharedAccountStorage, so signing in or switching on
//  either side is reflected on the other.
//

import SwiftUI

struct AccountView: View {
    @EnvironmentObject private var accountStore: AccountStore

    @State private var newAppleID = ""
    @State private var newPassword = ""
    @State private var isAddingAccount = false
    @State private var switchingAppleID: String?
    @State private var accountError: String?
    @State private var accountToRemove: SavedAccountSummary?
    @State private var appIDToDelete: ALTAppID?
    @State private var appIDSearch = ""

    private var filteredAppIDs: [ALTAppID] {
        guard !appIDSearch.isEmpty else { return accountStore.appIDs }
        return accountStore.appIDs.filter {
            $0.bundleIdentifier.localizedCaseInsensitiveContains(appIDSearch)
                || $0.name.localizedCaseInsensitiveContains(appIDSearch)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                StatusHeaderView(
                    title: "アカウント",
                    leftPillText: accountStore.isSignedIn ? "サインイン中" : "未サインイン"
                )
                .padding(.horizontal, 20)
                .padding(.top, 8)

                Form {
                    // 9.5.5: opaque grouped rows per Section;
                    // the container-level listRowBackground
                    // used until 9.5.4 never reached the
                    // rows, so translucent glass rows kept
                    // ghosting doubled text while scrolling.
                    currentAccountSection
                        .stikOpaqueGroupedRows()
                    savedAccountsSection
                        .stikOpaqueGroupedRows()
                    addAccountSection
                        .stikOpaqueGroupedRows()
                    appIDsSection
                        .stikOpaqueGroupedRows()
                }
                .scrollContentBackground(.hidden)
                .transaction { transaction in
                    transaction.animation = nil
                }
            }
            .background(Color(UIColor.systemGroupedBackground))
            .task {
                accountStore.reloadSharedState()
                await accountStore.refreshAppIDs()
            }
            .confirmationDialog(
                "保存済みアカウントを削除しますか？",
                isPresented: Binding(
                    get: { accountToRemove != nil },
                    set: { if !$0 { accountToRemove = nil } }
                )
            ) {
                Button("削除する", role: .destructive) {
                    if let accountToRemove {
                        accountStore.removeSavedAccount(appleID: accountToRemove.appleID)
                    }
                    accountToRemove = nil
                }
                Button("キャンセル", role: .cancel) { accountToRemove = nil }
            } message: {
                Text("\(accountToRemove?.appleID ?? "") の資格情報・セッション・証明書をこの端末から削除します。Apple側の証明書やApp IDは削除されません。")
            }
            .confirmationDialog(
                "App IDを削除しますか？",
                isPresented: Binding(
                    get: { appIDToDelete != nil },
                    set: { if !$0 { appIDToDelete = nil } }
                )
            ) {
                Button("削除する", role: .destructive) {
                    if let appIDToDelete {
                        deleteAppID(appIDToDelete)
                    }
                    appIDToDelete = nil
                }
                Button("キャンセル", role: .cancel) { appIDToDelete = nil }
            } message: {
                Text("「\(appIDToDelete?.bundleIdentifier ?? "")」をAppleのサーバーから削除します。このApp IDで署名されたアプリは、次回リフレッシュ時に作り直しが必要になります。")
            }
        }
    }

    // MARK: Current account

    @ViewBuilder
    private var currentAccountSection: some View {
        Section {
            if accountStore.isSignedIn {
                HStack {
                    Text("Apple ID")
                    Spacer()
                    Text(accountStore.appleID ?? "")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let team = accountStore.team {
                    HStack {
                        Text("チーム")
                        Spacer()
                        Text("\(team.name)（\(team.identifier)）")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                HStack {
                    Text("開発者証明書")
                    Spacer()
                    Text(accountStore.hasDeveloperCertificate ? "用意できています" : "まだありません")
                        .foregroundStyle(accountStore.hasDeveloperCertificate ? .green : .orange)
                }
                if accountStore.developerCertificateMatchesInstallProfile == false {
                    Text("本体のプロファイル証明書とStickStoreの証明書が一致していません。まず「マイアプリ」で本体をリフレッシュしてください。現在の証明書が使えない場合は、設定の「移行する」または本体設定の「移行して復旧」を使ってください。")
                        .stikMessage(.red)
                } else if accountStore.certificateBlockedByInstallCertificate {
                    Text("インストールに使われた証明書が登録済みのため、新しい証明書を作成できません。設定の「移行する」から証明書を作り直してください。")
                        .stikMessage(.orange)
                } else if let certificateError = accountStore.certificateError {
                    Text(certificateError)
                        .stikMessage(.red)
                }
                if let identity = accountStore.installIdentity,
                   let team = accountStore.team,
                   !identity.teamIdentifiers.contains(team.identifier) {
                    Text("本体は別チーム（\(identity.teamName ?? identity.teamIdentifiers.first ?? "")）でインストールされています。このアカウントで本体をリフレッシュすると、現在のアカウント用バンドルIDで別コピーとして入ります（元のアプリとデータは残ります）。")
                        .stikGuidance()
                }
                Button("サインアウト", role: .destructive) {
                    accountStore.signOut()
                }
                .font(.body.weight(.semibold))
            } else {
                Text("サインインしていません。下の「アカウントを追加」からサインインしてください。")
                    .foregroundStyle(.secondary)
            }
            if let accountError {
                Text(accountError)
                    .stikMessage(.red)
            }
        } header: {
            Text("現在のアカウント")
        } footer: {
            Text("アカウントはStickContainer本体と共有されます。本体でログインしても、こちらに反映されます。")
                .font(.subheadline)
        }
    }

    // MARK: Saved accounts

    @ViewBuilder
    private var savedAccountsSection: some View {
        if !accountStore.savedAccountSummaries.isEmpty {
            Section {
                ForEach(accountStore.savedAccountSummaries) { summary in
                    HStack(spacing: 12) {
                        Image(systemName: summary.isActive ? "checkmark.circle.fill" : "person.crop.circle")
                            .foregroundStyle(summary.isActive ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary.appleID)
                                .lineLimit(1)
                            Text(teamDescription(summary))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if summary.isActive {
                            Text("使用中")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.green)
                        } else if switchingAppleID == summary.appleID {
                            ProgressView()
                        } else {
                            Button("切り替え") {
                                switchAccount(summary)
                            }
                            .font(.body.weight(.semibold))
                            .buttonStyle(.bordered)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            accountToRemove = summary
                        } label: {
                            Label("削除", systemImage: "trash")
                        }
                    }
                }
            } header: {
                Text("保存済みアカウント")
            } footer: {
                Text("切り替えると、そのアカウントのセッション・チーム・証明書に切り替わります。左スワイプで保存済みアカウントを削除できます。")
                    .font(.subheadline)
            }
        }
    }

    private func teamDescription(_ summary: SavedAccountSummary) -> String {
        var parts: [String] = []
        if let teamName = summary.teamName {
            parts.append(teamName)
        }
        if let teamIdentifier = summary.teamIdentifier {
            parts.append(teamIdentifier)
        }
        parts.append(summary.hasCertificate ? "証明書あり" : "証明書なし")
        return parts.joined(separator: "・")
    }

    // MARK: Add account

    @ViewBuilder
    private var addAccountSection: some View {
        Section {
            TextField("Apple ID（メールアドレス）", text: $newAppleID)
                .keyboardType(.emailAddress)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            SecureField("パスワード", text: $newPassword)
            Button {
                addAccount()
            } label: {
                if isAddingAccount {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else {
                    Text("サインインして保存")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(newAppleID.isEmpty || newPassword.isEmpty || isAddingAccount)
        } header: {
            Text("アカウントを追加")
        } footer: {
            Text("ログインはAltStore方式です（リモートanisetteサーバー経由でGSA認証）。資格情報はこの端末内にのみ保存され、本体と共有されます。")
                .font(.subheadline)
        }
    }

    // MARK: App IDs

    @ViewBuilder
    private var appIDsSection: some View {
        Section {
            if !accountStore.isSignedIn {
                Text("サインインすると、このチームに登録済みのApp IDを確認できます。")
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("登録済みApp ID")
                    Spacer()
                    Text("\(accountStore.appIDs.count)件")
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await accountStore.refreshAppIDs() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(accountStore.isLoadingAppIDs)
                }
                if accountStore.isLoadingAppIDs {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("取得しています…")
                            .foregroundStyle(.secondary)
                    }
                }
                if let appIDError = accountStore.appIDError {
                    Text(appIDError)
                        .stikMessage(.red)
                }
                if accountStore.appIDs.count > 8 {
                    StikSearchField(text: $appIDSearch, prompt: "App IDを検索")
                }
                ForEach(filteredAppIDs, id: \.identifier) { appID in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(appID.bundleIdentifier)
                                .font(.subheadline)
                                .lineLimit(1)
                            Text(appIDDescription(appID))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            appIDToDelete = appID
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                }
            }
        } header: {
            Text("App ID")
        } footer: {
            Text("無料アカウントでは、App IDは7日間で10件まで登録できます（拡張も1件ずつ数えます）。不要なApp IDを削除すると枠を空けられますが、削除したApp IDのアプリは次回リフレッシュ時に作り直しになります。")
                .font(.subheadline)
        }
    }

    private func appIDDescription(_ appID: ALTAppID) -> String {
        var parts: [String] = []
        if !appID.name.isEmpty {
            parts.append(appID.name)
        }
        if let expiration = appID.expirationDate {
            parts.append("期限 \(expiration.formatted(date: .abbreviated, time: .omitted))")
        }
        return parts.joined(separator: "・")
    }

    // MARK: Actions

    private func switchAccount(_ summary: SavedAccountSummary) {
        switchingAppleID = summary.appleID
        accountError = nil
        Task {
            do {
                try await accountStore.switchAccount(to: summary.appleID)
                await accountStore.refreshAppIDs()
            } catch {
                accountError = error.localizedDescription
            }
            switchingAppleID = nil
        }
    }

    private func addAccount() {
        isAddingAccount = true
        accountError = nil
        Task {
            do {
                try await accountStore.signIn(appleID: newAppleID, password: newPassword)
                newAppleID = ""
                newPassword = ""
                await accountStore.refreshAppIDs()
            } catch {
                accountError = error.localizedDescription
            }
            isAddingAccount = false
        }
    }

    private func deleteAppID(_ appID: ALTAppID) {
        accountError = nil
        Task {
            do {
                try await accountStore.deleteAppID(appID)
            } catch {
                accountError = "App IDを削除できませんでした: \(error.localizedDescription)"
            }
        }
    }
}
