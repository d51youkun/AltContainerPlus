//
//  HostAccountSettingsView.swift
//  StickContainer host (overlay)
//
//  Apple ID sign-in on the host itself (9.4.0): signing in here
//  prepares the developer certificate and installs it as the
//  host's JIT-less certificate, without opening StickStore
//  first. The account state is shared with StickStore through
//  SharedAccountStorage (the store's home is inside this app's
//  container), so an account signed in or switched on either
//  side is reflected on the other. The existing "import
//  certificate from StickStore" route in Settings is kept as
//  well; this screen is an additional way to obtain the
//  certificate, not a replacement.
//
//  AccountStore / AnisetteClient / Keychain / CertMirror /
//  InstallIdentity / SharedAccountStorage are compiled into
//  both the host framework and the store app from the same
//  sources (the build scripts copy them in).
//

import SwiftUI

struct HostAccountSettingsView: View {
    @StateObject private var accountStore = AccountStore()

    @State private var appleID = ""
    @State private var password = ""
    @State private var verificationCode = ""
    @State private var isWorking = false
    @State private var switchingAppleID: String?
    @State private var message: String?
    @State private var errorMessage: String?
    @State private var accountToRemove: SavedAccountSummary?
    @State private var certificateInstalled = LCSharedUtils.certificatePassword() != nil
    /// Set while the 「新しい証明書を作成」 confirmation is
    /// showing: what creating a new certificate would have
    /// to revoke first.
    @State private var newCertificateRequirement: AccountStore.NewCertificateRevocationRequirement?

    var body: some View {
        Form {
            currentAccountSection
            savedAccountsSection
            addAccountSection
        }
        .environment(\.defaultMinListRowHeight, 54)
        .transaction { $0.animation = nil }
        .navigationTitle("Apple ID")
        .task {
            accountStore.reloadSharedState()
            // If the shared account already has a certificate
            // (e.g. prepared in StickStore), reflect it into the
            // host without a network round trip.
            if accountStore.isSignedIn, accountStore.hasDeveloperCertificate {
                applyExistingCertificate()
            }
        }
        .alert("確認コード", isPresented: $accountStore.isVerificationCodeNeeded) {
            TextField("6桁のコード", text: $verificationCode)
                .keyboardType(.numberPad)
            Button("送信") {
                accountStore.submitVerificationCode(verificationCode.isEmpty ? nil : verificationCode)
                verificationCode = ""
            }
            Button("キャンセル", role: .cancel) {
                accountStore.submitVerificationCode(nil)
                verificationCode = ""
            }
        } message: {
            Text("Apple IDの2ファクタ認証コードを入力してください。信頼済みデバイスに届きます。")
        }
    }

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
                    Text("JITなしモード用証明書")
                    Spacer()
                    Text(certificateInstalled ? "設定済み" : "未設定")
                        .foregroundStyle(certificateInstalled ? .green : .orange)
                }
                if jitLessCertificateMatchesInstallProfile == false {
                    Text("本体のプロファイル証明書とJITなしモード用証明書が一致していません。この状態ではJITなし診断やStickStore起動が失敗することがあります。証明書を再作成せず、現在の証明書で本体をリフレッシュ／再インストールしてください。StickStoreが開けない場合は、外部インストーラで本体を入れ直してください。")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                } else if accountStore.certificateBlockedByInstallCertificate {
                    Text("インストールに使われた証明書が登録済みのため、通常の証明書再作成では失効できません。StickStoreの設定にある「移行する」から、証明書を作り直して本体を入れ直すまで一括で行ってください。")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                } else if let certificateError = accountStore.certificateError {
                    Text(certificateError)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                }
                Button {
                    prepareAndInstallCertificate()
                } label: {
                    if isWorking {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("証明書を用意して本体に設定")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isWorking)
                Button {
                    confirmCreateNewCertificate()
                } label: {
                    if isWorking {
                        ProgressView()
                    } else {
                        HStack {
                            Text("既存を失効して新しい証明書を作成")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.red)
                            Spacer()
                        }
                    }
                }
                .disabled(isWorking || jitLessCertificateMatchesInstallProfile == false)
                Button("サインアウト", role: .destructive) {
                    accountStore.signOut()
                }
                .font(.body.weight(.semibold))
            } else {
                Text("サインインしていません。下からサインインすると、JITなしモード用証明書をこの画面で用意できます。")
                    .foregroundStyle(.secondary)
            }
            certificateDiagnosticRows
            if let message {
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
            }
        } header: {
            Text("現在のアカウント")
        } footer: {
            Text("アカウントはStickStoreと共有されます。どちらでログイン・切り替えしても、もう片方に反映されます。StickStoreからの証明書インポートも従来どおり使えます。")
                .font(.subheadline)
        }
            .alert(
                "新しい証明書を作成しますか？",
                isPresented: Binding(
                    get: { newCertificateRequirement != nil },
                    set: { if !$0 { newCertificateRequirement = nil } }
                )
            ) {
                Button("失効して新しい証明書を作成", role: .destructive) {
                    newCertificateRequirement = nil
                    createNewCertificate()
                }
                Button("キャンセル", role: .cancel) { newCertificateRequirement = nil }
            } message: {
                Text(newCertificateConfirmationMessage)
            }
    }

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
            }
                    .alert(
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
                        Text("\(accountToRemove?.appleID ?? "") の資格情報・セッション・証明書をこの端末から削除します。")
                    }
        }
    }

    @ViewBuilder
    private var addAccountSection: some View {
        Section {
            TextField("Apple ID（メールアドレス）", text: $appleID)
                .keyboardType(.emailAddress)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            SecureField("パスワード", text: $password)
            Button {
                signIn()
            } label: {
                if isWorking {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else {
                    Text("サインインして証明書を用意")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(appleID.isEmpty || password.isEmpty || isWorking)
        } header: {
            Text("アカウントを追加")
        } footer: {
            Text("ログインはAltStore方式です（リモートanisetteサーバー経由でGSA認証、2FA対応）。資格情報はこの端末内にのみ保存され、StickStoreと共有されます。")
                .font(.subheadline)
        }
    }

    /// Serial of the certificate currently installed as the
    /// host's JIT-less certificate, parsed from the same
    /// app-group defaults the signer reads.
    private var jitLessCertificateSerial: String? {
        guard let data = LCUtils.appGroupUserDefault.data(forKey: "LCCertificateData") else {
            return nil
        }
        let password = LCUtils.appGroupUserDefault.string(forKey: "LCCertificatePassword") ?? ""
        return ALTCertificate(p12Data: data, password: password)?.serialNumber
    }

    /// Whether the JIT-less certificate is the same
    /// certificate the embedded provisioning profile was
    /// issued for. `nil` when either side is unknown.
    private var jitLessCertificateMatchesInstallProfile: Bool? {
        guard let serial = jitLessCertificateSerial,
              let identity = accountStore.installIdentity,
              !identity.certificateSerials.isEmpty else {
            return nil
        }
        let normalized = InstallIdentity.normalizedSerial(serial)
        return identity.certificateSerials.contains {
            InstallIdentity.normalizedSerial($0) == normalized
        }
    }

    @ViewBuilder
    private var certificateDiagnosticRows: some View {
        if let identity = accountStore.installIdentity {
            HStack(alignment: .firstTextBaseline) {
                Text("本体プロファイル証明書")
                Spacer()
                Text(identity.certificateSerials.isEmpty ? "不明" : identity.certificateSerials.joined(separator: ", "))
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
            HStack(alignment: .firstTextBaseline) {
                Text("JITなし証明書")
                Spacer()
                Text(jitLessCertificateSerial ?? "未設定")
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
            HStack {
                Text("証明書の一致")
                Spacer()
                Text(jitLessCertificateMatchesInstallProfile == true ? "一致" : (jitLessCertificateMatchesInstallProfile == false ? "不一致" : "確認できません"))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(jitLessCertificateMatchesInstallProfile == true ? .green : (jitLessCertificateMatchesInstallProfile == false ? .red : .orange))
            }
            HStack {
                Text("get-task-allow")
                Spacer()
                Text(identity.getTaskAllow == true ? "true" : (identity.getTaskAllow == false ? "false" : "不明"))
                    .foregroundStyle(identity.getTaskAllow == true ? .green : .orange)
            }
            if identity.getTaskAllow == false {
                Text("プロファイルのget-task-allowがfalseです。JITなしモードには開発用プロファイルでインストールされた本体が必要です。外部インストーラで入れ直してください。")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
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

    // MARK: Actions

    private func signIn() {
        isWorking = true
        message = nil
        errorMessage = nil
        Task {
            do {
                try await accountStore.signIn(appleID: appleID, password: password)
                appleID = ""
                password = ""
                try await prepareAndInstallCertificateAsync()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func switchAccount(_ summary: SavedAccountSummary) {
        switchingAppleID = summary.appleID
        message = nil
        errorMessage = nil
        Task {
            do {
                try await accountStore.switchAccount(to: summary.appleID)
                try await prepareAndInstallCertificateAsync()
            } catch {
                errorMessage = error.localizedDescription
            }
            switchingAppleID = nil
        }
    }

    private func prepareAndInstallCertificate() {
        isWorking = true
        message = nil
        errorMessage = nil
        Task {
            do {
                try await prepareAndInstallCertificateAsync()
            } catch CertificatePreparationError.installCertificateOnly {
                // Only the install certificate is registered.
                // The normal route must not revoke it (9.5.1);
                // present the migration guidance instead of a
                // destructive confirmation.
                await presentRevocationConfirmation()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    /// Fetches what creating a new certificate would have to
    /// revoke and presents the confirmation alert only when
    /// the install certificate is not among them. When the
    /// portal list lags or the install certificate is
    /// included, show migration guidance instead of offering
    /// a destructive route that would strand the host
    /// profile on a revoked certificate (9.5.1).
    private func presentRevocationConfirmation() async {
        let latest = try? await accountStore.newCertificateRevocationRequirement()
        if let latest, latest.certificateCount > 0, !latest.includesInstallCertificate {
            newCertificateRequirement = latest
        } else {
            errorMessage = CertificatePreparationError.installCertificateRevocationBlocked.errorDescription
        }
    }

    private func prepareAndInstallCertificateAsync() async throws {
        let p12 = try await accountStore.prepareDeveloperCertificate()
        let certificate = try installCertificate(p12)
        message = "証明書を用意して本体に設定しました（シリアル \(certificate.serialNumber)）。"
    }

    /// Impact text for the 「新しい証明書を作成」
    /// confirmation. Revoking is never done silently: the
    /// dialog states how many certificates would be revoked
    /// and what stops working. The install certificate is
    /// never part of this route (9.5.1).
    private var newCertificateConfirmationMessage: String {
        guard let requirement = newCertificateRequirement else { return "" }
        return "登録済みの開発者証明書 \(requirement.certificateCount) 件を失効して、新しい証明書を作成します。失効した証明書で署名したアプリは起動できなくなります。本体のインストール証明書はこの操作では失効しません。\n\n作成した証明書はJITなしモード用として本体に設定され、StickStore側にも反映されます。"
    }

    /// 「新しい証明書を作成」: check what would have to be
    /// revoked first. With nothing registered, create right
    /// away; otherwise show the confirmation dialog and only
    /// revoke after the user accepts the impact.
    private func confirmCreateNewCertificate() {
        guard jitLessCertificateMatchesInstallProfile != false else {
            errorMessage = "本体のプロファイル証明書とJITなしモード用証明書が一致していないため、証明書を再作成できません。現在の証明書で本体をリフレッシュ／再インストールしてください。"
            return
        }
        isWorking = true
        message = nil
        errorMessage = nil
        Task {
            do {
                let requirement = try await accountStore.newCertificateRevocationRequirement()
                if requirement.includesInstallCertificate {
                    errorMessage = CertificatePreparationError.installCertificateRevocationBlocked.errorDescription
                } else if requirement.certificateCount == 0 {
                    do {
                        try await createNewCertificateAsync(revokingExisting: false)
                    } catch CertificatePreparationError.existingCertificatesRequireRevocation {
                        // The list lagged behind reality: a
                        // certificate IS registered. Present
                        // the revocation confirmation rather
                        // than the dead-end "revoke first"
                        // error with no way to revoke.
                        await presentRevocationConfirmation()
                    }
                } else {
                    newCertificateRequirement = requirement
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func createNewCertificate() {
        isWorking = true
        message = nil
        errorMessage = nil
        Task {
            do {
                try await createNewCertificateAsync(revokingExisting: true)
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func createNewCertificateAsync(revokingExisting: Bool) async throws {
        let p12 = try await accountStore.createNewDeveloperCertificate(revokingExisting: revokingExisting)
        let certificate = try installCertificate(p12)
        message = "新しい証明書を作成して本体に設定しました（シリアル \(certificate.serialNumber)）。StickStore側にも反映されています。"
    }

    private func applyExistingCertificate() {
        guard let p12 = CertMirror.developerP12() else { return }
        do {
            try installCertificate(p12)
        } catch {
            // A mirrored .p12 that does not parse with the
            // canonical password is broken leftovers from an
            // older build. Discard it (and the keychain copy)
            // so the next preparation recreates a verified
            // one, instead of failing this same way on every
            // visit to this screen.
            CertMirror.clearDeveloper()
            Keychain.remove(forKey: "signingCertificateP12")
            Keychain.remove(forKey: "signingCertificateSerial")
            certificateInstalled = false
            errorMessage = "保存されていた証明書が読み取れなかったため破棄しました。「証明書を用意して本体に設定」で作り直してください。"
        }
    }

    /// Installs a developer-certificate .p12 (empty password) as
    /// the host's JIT-less certificate, validated the same way
    /// as a file import or the StickStore import.
    @discardableResult
    private func installCertificate(_ p12: Data) throws -> ALTCertificate {
        let certificate = try CertificateP12Validator.validate(p12, password: CertMirror.developerP12Password)
        LCUtils.appGroupUserDefault.set(p12, forKey: "LCCertificateData")
        LCUtils.appGroupUserDefault.set(CertMirror.developerP12Password, forKey: "LCCertificatePassword")
        LCUtils.appGroupUserDefault.set(NSDate.now, forKey: "LCCertificateUpdateDate")
        UserDefaults.standard.set(LCSharedUtils.appGroupID(), forKey: "LCAppGroupID")
        certificateInstalled = true
        return certificate
    }
}

/// Validates a developer-certificate .p12 by parsing it with
/// AltSign — the same parser StickStore signs with.
///
/// LCUtils.getCertTeamId delegates to ZSigner
/// (Frameworks/ZSign.dylib); on device (9.4.0) it returned nil
/// for the very .p12 StickStore had created and just signed
/// with, so the host login flow and the StickStore import both
/// failed with a bare "could not verify" even though the
/// account showed a certificate. Parsing here keeps the check
/// meaningful (right password, intact PKCS#12 carrying a
/// private key) and lets failures say what actually went
/// wrong. Used by this screen and by LCSettingsView's
/// certificate imports (patch 0006).
enum CertificateP12Validator {
    static func validate(_ p12: Data, password: String) throws -> ALTCertificate {
        guard !p12.isEmpty else {
            throw NSError(domain: "StickContainer", code: -33, userInfo: [NSLocalizedDescriptionKey: "証明書データが空です。StickStoreでサインインし直してから、もう一度お試しください。"])
        }
        guard let certificate = ALTCertificate(p12Data: p12, password: password) else {
            throw NSError(domain: "StickContainer", code: -34, userInfo: [NSLocalizedDescriptionKey: "証明書（.p12、\(p12.count)バイト）を読み取れませんでした。パスワードが違うか、データが壊れています。"])
        }
        return certificate
    }
}
