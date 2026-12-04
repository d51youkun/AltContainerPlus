//
//  JITView.swift
//  AltContainer integrated store
//
//  JIT enablement, the StikDebug half of this app: pick an installed
//  app and enable JIT for it (process-control launch + debugserver
//  attach over the RSD tunnel). The embedded StikDebug remains
//  available in AltContainer as a fallback.
//

import SwiftUI

struct JITView: View {
    @State private var apps: [DeviceLink.InstalledAppInfo] = []
    @State private var isLoading = false
    @State private var isEnabling = false
    @State private var errorText: String?
    @State private var logLines: [String] = []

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
                            }
                            Spacer()
                            Button("JITを有効化") {
                                enableJIT(for: app)
                            }
                            .buttonStyle(.bordered)
                            .tint(SettingsStore.accentColor)
                            .disabled(isEnabling)
                        }
                    }
                } header: {
                    Text("アプリを選んでJITを有効化")
                } footer: {
                    Text("アプリをデバッガ経由で起動し、JITを有効化します。VPN（LocalDevVPN等）とペアリングが必要です。")
                }

                if !logLines.isEmpty {
                    Section("ログ") {
                        ForEach(Array(logLines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("JIT")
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

    private func enableJIT(for app: DeviceLink.InstalledAppInfo) {
        isEnabling = true
        errorText = nil
        logLines = ["\(app.name) のJITを有効化しています…"]
        Task.detached(priority: .userInitiated) {
            do {
                try DeviceLink.shared.enableJIT(bundleID: app.bundleID) { line in
                    Task { @MainActor in
                        logLines.append(line)
                    }
                }
                await MainActor.run {
                    isEnabling = false
                }
            } catch {
                await MainActor.run {
                    errorText = error.localizedDescription
                    isEnabling = false
                }
            }
        }
    }
}
