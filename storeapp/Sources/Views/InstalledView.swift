//
//  InstalledView.swift
//  AltContainer integrated store
//
//  Apps installed on the device (via installation_proxy). Apps this
//  store installed before get a Refresh button; everything can be
//  uninstalled from here.
//

import SwiftUI

struct InstalledView: View {
    @EnvironmentObject private var coordinator: InstallCoordinator
    @EnvironmentObject private var accountStore: AccountStore
    @EnvironmentObject private var importedStore: ImportedCertificateStore

    @State private var apps: [DeviceLink.InstalledAppInfo] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var confirmUninstall: DeviceLink.InstalledAppInfo?

    var body: some View {
        NavigationStack {
            List {
                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    ForEach(apps) { app in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name)
                                    .font(.headline)
                                    .lineLimit(1)
                                Text(app.bundleID)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if !app.version.isEmpty {
                                    Text("バージョン \(app.version)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if let record = RefreshRegistry.record(for: app.bundleID) {
                                    Text("このストアで管理中（前回: \(record.lastRefreshed.formatted(date: .abbreviated, time: .shortened))）")
                                        .font(.caption2)
                                        .foregroundStyle(SettingsStore.accentColor)
                                }
                            }
                            Spacer()
                            if let record = RefreshRegistry.record(for: app.bundleID) {
                                Button("更新") {
                                    coordinator.refresh(record: record, accountStore: accountStore, importedStore: importedStore)
                                }
                                .buttonStyle(.bordered)
                                .tint(SettingsStore.accentColor)
                                .disabled(coordinator.isWorking)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button("アンインストール", role: .destructive) {
                                confirmUninstall = app
                            }
                        }
                    }
                } header: {
                    Text("デバイス上のアプリ")
                } footer: {
                    Text("一覧はデバイスから取得します。VPN（LocalDevVPN等）とペアリングが必要です。「このストアで管理中」のアプリは元のIPAをキャッシュしているため、そのままリフレッシュできます。")
                }
            }
            .navigationTitle("インストール済み")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        load()
                    } label: {
                        if isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
            }
            .task {
                if apps.isEmpty {
                    load()
                }
            }
            .confirmationDialog(
                "アンインストールしますか？",
                isPresented: Binding(get: { confirmUninstall != nil }, set: { if !$0 { confirmUninstall = nil } }),
                titleVisibility: .visible
            ) {
                Button("アンインストール", role: .destructive) {
                    if let app = confirmUninstall {
                        uninstall(app)
                    }
                    confirmUninstall = nil
                }
                Button("キャンセル", role: .cancel) { confirmUninstall = nil }
            } message: {
                Text(confirmUninstall?.name ?? "")
            }
        }
    }

    private func load() {
        isLoading = true
        errorText = nil
        Task.detached(priority: .userInitiated) {
            do {
                let fetched = try DeviceLink.shared.installedApps()
                await MainActor.run {
                    apps = fetched
                    isLoading = false
                }
            } catch {
                await MainActor.run {
                    errorText = error.localizedDescription
                    isLoading = false
                }
            }
        }
    }

    private func uninstall(_ app: DeviceLink.InstalledAppInfo) {
        Task.detached(priority: .userInitiated) {
            do {
                try DeviceLink.shared.uninstall(bundleID: app.bundleID)
                await MainActor.run {
                    RefreshRegistry.remove(bundleID: app.bundleID)
                    load()
                }
            } catch {
                await MainActor.run {
                    errorText = error.localizedDescription
                }
            }
        }
    }
}
