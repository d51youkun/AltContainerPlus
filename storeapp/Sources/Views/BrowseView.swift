//
//  BrowseView.swift
//  StickContainer (integrated store) — StikStore "Browse" port
//
//  REPLACES StoreView.swift (8.2.0); AppIconView moves here with it.
//  News cards on top, then per-source sections with GET pill
//  buttons. iPad gets a 2–3 column card grid via adaptive columns
//  (a phone-width window naturally falls back to one column).
//

import SwiftUI
import UniformTypeIdentifiers

struct BrowseView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var coordinator: InstallCoordinator
    @EnvironmentObject private var accountStore: AccountStore
    @EnvironmentObject private var importedStore: ImportedCertificateStore

    @State private var searchText = ""
    @State private var importingIPA = false
    @State private var addingSource = false
    @State private var newSourceURL = ""

    private let columns = [GridItem(.adaptive(minimum: 330, maximum: 560), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StatusHeaderView(
                        title: "見つける",
                        leftPillText: headerPillText,
                        leftPillIsWarning: (ExpiryCalculator.nearestDaysRemaining(importedStore: importedStore) ?? 99) <= 2
                    )

                    StikSearchField(text: $searchText, prompt: "アプリを検索")

                    if let error = sourceStore.lastError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    newsSection
                    sourceSections

                    if sourceStore.sources.isEmpty && !sourceStore.isLoading {
                        Text("ソースを読み込めていません。下に引いて再読み込みするか、設定を確認してください。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .frame(maxWidth: 1180)
                .frame(maxWidth: .infinity)
            }
            .background(GlassPageBackground())
            .refreshable { await sourceStore.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { addingSource = true } label: {
                        Image(systemName: "plus.circle")
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                FloatingPlusButton { importingIPA = true }
                    .padding(.trailing, 22)
                    .padding(.bottom, 100)
            }
            .task {
                if sourceStore.sources.isEmpty {
                    await sourceStore.refresh()
                }
                // Pick up a host hand-off (multi-container IPA,
                // refresh-all request) even when the store was
                // already open when the file arrived.
                await StoreInboxRunner.run(coordinator: coordinator, accountStore: accountStore, importedStore: importedStore)
            }
            .fileImporter(isPresented: $importingIPA, allowedContentTypes: IPAPicker.contentTypes) { result in
                if case .success(let url) = result {
                    if IPAPicker.isIPA(url) {
                        coordinator.prepareFromLocalIPA(url)
                    } else {
                        coordinator.errorMessage = "IPAファイルを選んでください。"
                    }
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

    private var headerPillText: String? {
        if let days = ExpiryCalculator.nearestDaysRemaining(importedStore: importedStore) {
            return days > 0 ? "あと\(days)日" : "期限切れあり"
        }
        return accountStore.isSignedIn ? "サインイン中" : "未サインイン"
    }

    // MARK: News (StikStore News Feed)

    @ViewBuilder
    private var newsSection: some View {
        // One card per source: only its newest news item is shown.
        let news = sourceStore.sources.compactMap { source in
            (source.news ?? []).max { ($0.date ?? "") < ($1.date ?? "") }
        }
        if !news.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("ニュース")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(news) { item in
                            StikCard {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.headline)
                                        .lineLimit(2)
                                    if let caption = item.caption {
                                        Text(caption)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(3)
                                    }
                                    if let date = item.date {
                                        Text(date)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(width: 280, alignment: .leading)
                                .padding(14)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Sources

    @ViewBuilder
    private var sourceSections: some View {
        ForEach(Array(sourceStore.sources.enumerated()), id: \.element.id) { index, source in
            let apps = filteredApps(of: source)
            if !apps.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(index == 0 ? "注目" : source.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(apps) { app in
                            StikCard {
                                HStack(spacing: 12) {
                                    AppIconView(urlString: app.iconURL)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name)
                                            .font(.body.weight(.semibold))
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
                                    GetPillButton {
                                        coordinator.prepareFromSourceApp(app)
                                    }
                                    .disabled(coordinator.isWorking)
                                }
                                .padding(12)
                            }
                        }
                    }
                }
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

// MARK: - App icon (moved from StoreView.swift)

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
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(SettingsStore.accentColor.opacity(0.2))
            .overlay {
                Image(systemName: "app")
                    .foregroundStyle(SettingsStore.accentColor)
            }
    }
}
