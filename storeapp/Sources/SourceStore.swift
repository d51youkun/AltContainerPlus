//
//  SourceStore.swift
//  AltContainer integrated store
//
//  AltStore-format sources (the JSON feeds AltStore/SideStore use).
//  Sources are persisted as URLs; their contents are fetched and
//  cached in memory. The AltContainer source is added by default.
//

import Foundation

struct StoreSource: Codable, Identifiable {
    var name: String
    var identifier: String
    var sourceURL: String?
    var apps: [SourceApp]
    var news: [SourceNews]?

    var id: String { identifier }

    private enum CodingKeys: String, CodingKey {
        case name, identifier, sourceURL, apps, news
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "ソース"
        identifier = try container.decodeIfPresent(String.self, forKey: .identifier) ?? UUID().uuidString
        sourceURL = try container.decodeIfPresent(String.self, forKey: .sourceURL)
        apps = try container.decodeIfPresent([SourceApp].self, forKey: .apps) ?? []
        news = try container.decodeIfPresent([SourceNews].self, forKey: .news)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(identifier, forKey: .identifier)
        try container.encodeIfPresent(sourceURL, forKey: .sourceURL)
        try container.encode(apps, forKey: .apps)
        try container.encodeIfPresent(news, forKey: .news)
    }
}

struct SourceAppVersion: Codable {
    var version: String
    var date: String?
    var downloadURL: String
    var size: Int64?
    var localizedDescription: String?

    private enum CodingKeys: String, CodingKey {
        case version, date, downloadURL, size, localizedDescription
    }
}

struct SourceApp: Codable, Identifiable {
    var name: String
    var bundleIdentifier: String
    var developerName: String?
    var subtitle: String?
    var localizedDescription: String?
    var iconURL: String?
    var tintColor: String?
    var version: String?
    var versionDate: String?
    var downloadURL: String?
    var size: Int64?
    var screenshotURLs: [String]?
    var versions: [SourceAppVersion]?

    var id: String { bundleIdentifier }

    /// The newest downloadable version entry for this app.
    var latestVersion: SourceAppVersion? {
        if let versions, let first = versions.first {
            return first
        }
        guard let downloadURL else { return nil }
        return SourceAppVersion(
            version: version ?? "",
            date: versionDate,
            downloadURL: downloadURL,
            size: size,
            localizedDescription: localizedDescription
        )
    }

    private enum CodingKeys: String, CodingKey {
        case name, bundleIdentifier, developerName, subtitle, localizedDescription
        case iconURL, tintColor, version, versionDate, downloadURL, size
        case screenshotURLs, versions
    }
}

struct SourceNews: Codable, Identifiable {
    var title: String
    var identifier: String
    var caption: String?
    var date: String?
    var imageURL: String?
    var url: String?
    var appID: String?
    var notify: Bool?

    var id: String { identifier }

    private enum CodingKeys: String, CodingKey {
        case title, identifier, caption, date, imageURL, url, appID, notify
    }
}

@MainActor
final class SourceStore: ObservableObject {
    @Published private(set) var sources: [StoreSource] = []
    @Published private(set) var isLoading = false
    @Published var lastError: String?

    static let defaultSourceURL = "https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/apps_altcontainerplus.json"

    private let urlsKey = "storeSourceURLs"

    var sourceURLs: [String] {
        get {
            let stored = UserDefaults.standard.stringArray(forKey: urlsKey)
            return stored ?? [Self.defaultSourceURL]
        }
        set {
            UserDefaults.standard.set(newValue, forKey: urlsKey)
        }
    }

    func addSource(urlString: String) {
        var urls = sourceURLs
        guard !urls.contains(urlString) else { return }
        urls.append(urlString)
        sourceURLs = urls
    }

    func removeSource(urlString: String) {
        sourceURLs = sourceURLs.filter { $0 != urlString }
        sources = sources.filter { $0.sourceURL != urlString }
    }

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        var fetched: [StoreSource] = []
        var errors: [String] = []
        for urlString in sourceURLs {
            guard let url = URL(string: urlString) else { continue }
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                var source = try JSONDecoder().decode(StoreSource.self, from: data)
                source.sourceURL = urlString
                fetched.append(source)
            } catch {
                errors.append("\(url.host ?? urlString): \(error.localizedDescription)")
            }
        }
        sources = fetched
        lastError = errors.isEmpty ? nil : errors.joined(separator: "\n")
    }
}
