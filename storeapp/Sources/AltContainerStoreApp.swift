//
//  AltContainerStoreApp.swift
//  AltContainer integrated store (rebuild 8.1.0)
//
//  One built-in app that covers both roles the rebuild requires:
//  the store (Apple ID / certificate-import signing, AltStore-format
//  sources, install & refresh) and JIT enablement — StikStore-style,
//  built from AltStore's AltSign and StikDebug's idevice library.
//  UI is Japanese throughout, blue by default.
//

import SwiftUI

@main
struct AltContainerStoreApp: App {
    @StateObject private var accountStore = AccountStore()
    @StateObject private var sourceStore = SourceStore()
    @StateObject private var importedStore = ImportedCertificateStore()
    @StateObject private var coordinator = InstallCoordinator()
    @State private var verificationCode = ""

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(accountStore)
                .environmentObject(sourceStore)
                .environmentObject(importedStore)
                .environmentObject(coordinator)
                .tint(SettingsStore.accentColor)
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
                .alert("エラー", isPresented: Binding(
                    get: { coordinator.errorMessage != nil },
                    set: { if !$0 { coordinator.errorMessage = nil } }
                )) {
                    Button("OK") { coordinator.errorMessage = nil }
                } message: {
                    Text(coordinator.errorMessage ?? "")
                }
                .alert("完了", isPresented: Binding(
                    get: { coordinator.completionMessage != nil },
                    set: { if !$0 { coordinator.completionMessage = nil } }
                )) {
                    Button("OK") { coordinator.completionMessage = nil }
                } message: {
                    Text(coordinator.completionMessage ?? "")
                }
                .overlay {
                    if coordinator.isWorking {
                        ZStack {
                            Color.black.opacity(0.25).ignoresSafeArea()
                            VStack(spacing: 12) {
                                ProgressView()
                                    .scaleEffect(1.3)
                                Text(coordinator.statusText ?? "処理中…")
                                    .font(.subheadline)
                                    .multilineTextAlignment(.center)
                                if coordinator.progress > 0 {
                                    ProgressView(value: coordinator.progress)
                                        .frame(width: 200)
                                }
                            }
                            .padding(24)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            StoreView()
                .tabItem {
                    Label("ストア", systemImage: "storefront")
                }
            InstalledView()
                .tabItem {
                    Label("インストール済み", systemImage: "square.grid.2x2")
                }
            JITView()
                .tabItem {
                    Label("JIT", systemImage: "bolt")
                }
            SettingsView()
                .tabItem {
                    Label("設定", systemImage: "gearshape")
                }
        }
    }
}
