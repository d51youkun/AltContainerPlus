//
//  StoreView.swift
//  AltContainer integrated store
//
//  Browse AltStore-format sources: news at the top, then apps from
//  every added source. Also the entry point for installing an IPA
//  file picked from Files.
//

import SwiftUI
import UniformTypeIdentifiers

struct StoreView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var coordinator: InstallCoordinator
    @State private var searchText = ""
    @State private var importingIPA = false
    @State private var addingSource = false
    @State private var newSourceURL = ""

    var body: some View {
        NavigationStack {
            List {
                if let error = sourceStore.lastError {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                let news = sourceStore.sources.flatMap { $0.news ?? [] }
                if !news.isEmpty {
                    Section("ニュース") {
                        ForEach(news) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.headline)
                                if let caption = item.caption {
                                    Text(caption)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                if let date = item.date {
                                    Text(date)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                ForEach(sourceStore.sources) { source in
                    Section(source.name) {
                        ForEach(filteredApps(of: source)) { app in
                            HStack(spacing: 12) {
                                AppIconView(urlString: app.iconURL)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name)
                                        .font(.headline)
                                        .lineLimit(1)
                                    Text(app.subtitle ?? app.developerName ?? app.bundleIdentifier)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    if let version = app.latestVersion?.version, !version.isEmpty {
                                        Text("バージョン \(version)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button("入手") {
                                    coordinator.prepareFromSourceApp(app)
                                }
                                .buttonStyle(.bordered)
                                .tint(SettingsStore.accentColor)
                                .disabled(coordinator.isWorking)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                if sourceStore.sources.isEmpty && !sourceStore.isLoading {
                    Section {
                        Text("ソースを読み込めていません。下に引いて再読み込みするか、設定を確認してください。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("ストア")
            .searchable(text: $searchText, prompt: "アプリを検索")
            .refreshable {
                await sourceStore.refresh()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            importingIPA = true
                        } label: {
                            Label("IPAファイルからインストール", systemImage: "doc.badge.plus")
                        }
                        Button {
                            addingSource = true
                        } label: {
                            Label("ソースを追加", systemImage: "plus.circle")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .task {
                if sourceStore.sources.isEmpty {
                    await sourceStore.refresh()
                }
            }
            .fileImporter(isPresented: $importingIPA, allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]) { result in
                if case .success(let url) = result {
                    coordinator.prepareFromLocalIPA(url)
                }
            }
            .alert("ソースを追加", isPresented: $addingSource) {
                TextField("https://example.com/source.json", text: $newSourceURL)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("追加") {
                    let trimmed = newSourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        sourceStore.addSource(urlString: trimmed)
                        Task { await sourceStore.refresh() }
                    }
                    newSourceURL = ""
                }
                Button("キャンセル", role: .cancel) { newSourceURL = "" }
            } message: {
                Text("AltStore形式のソースURLを入力してください。")
            }
            .sheet(isPresented: $coordinator.showDetail) {
                AppDetailView()
            }
        }
    }

    private func filteredApps(of source: StoreSource) -> [SourceApp] {
        guard !searchText.isEmpty else { return source.apps }
        return source.apps.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.bundleIdentifier.localizedCaseInsensitiveContains(searchText)
        }
    }
}

struct AppIconView: View {
    let urlString: String?

    var body: some View {
        Group {
            if let urlString, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 11))
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 11)
            .fill(SettingsStore.accentColor.opacity(0.2))
            .overlay {
                Image(systemName: "app")
                    .foregroundStyle(SettingsStore.accentColor)
            }
    }
}
