//
//  AnisetteClient.swift
//  AltContainer integrated store
//
//  Fetches anisette data exactly the way AltStore Classic does when it
//  runs "AltServerless": from a remote anisette server speaking the v3
//  protocol. The ADI provisioning crypto runs on the server (real
//  Apple libraries); this client only relays Apple's start/finish
//  provisioning messages over a WebSocket. Nothing is provisioned
//  on-device against Apple's PKM endpoints — that on-device flow is
//  what failed inside the SideStore-based store ("applepkm").
//
//  Recipe (from AltStore Classic's FetchAnisetteDataOperation):
//   1. Server list: SideStore's published list
//      (https://servers.sidestore.io/servers.json), tried in
//      list order behind SideStore's default server
//      (https://ani.sidestore.io) — the priority the user
//      asked to match. Until 9.3.2 AltStore's list was
//      shuffled and the first success remembered forever
//      with no fallback, which pinned the device to
//      ani.jkcoxson.com.
//   2. GET  <server>/v3/client_info        -> { client_info, user_agent }
//   3. If no cached identity + adi.pb for this client_info, provision:
//        - POST https://gsa.apple.com/grandslam/GsService2/lookup (plist)
//          -> midStartProvisioning / midFinishProvisioning URLs
//        - WebSocket <server>/v3/provisioning_session, answering
//          GiveIdentifier / GiveStartProvisioningData (SPIM from Apple)
//          / GiveEndProvisioningData (CPIM -> PTM+TK from Apple)
//          until ProvisioningSuccess returns the adi_pb.
//      Identity: 16 random bytes kept in the keychain. localUserID is
//      its SHA-256 hex (uppercase); deviceID is a UUID built from the
//      same bytes; the device serial number is the fixed value
//      "C02LKHBBFD57", exactly like AltStore Classic.
//   4. POST <server>/v3/get_headers { identifier, adi_pb }
//      -> X-Apple-I-MD-M / X-Apple-I-MD / X-Apple-I-MD-RINFO.
//

import Foundation
import CryptoKit

enum AnisetteError: LocalizedError {
    case serverListUnavailable
    case serverUnavailable(String)
    case invalidResponse(String)
    case appleLookupFailed(String)

    var errorDescription: String? {
        switch self {
        case .serverListUnavailable:
            return "anisetteサーバーの一覧を取得できませんでした。ネットワーク接続を確認してください。"
        case .serverUnavailable(let detail):
            return "anisetteサーバーに接続できませんでした（\(detail)）"
        case .invalidResponse(let detail):
            return "anisetteサーバーから不正な応答が返りました（\(detail)）"
        case .appleLookupFailed(let detail):
            return "AppleのプロビジョニングURL取得に失敗しました（\(detail)）"
        }
    }
}

/// Anisette server preference, shared between host and store
/// through SharedAccountStorage. SideStore's priority: a manual
/// custom server if the user entered one, otherwise SideStore's
/// default, then SideStore's published list in order.
enum AnisettePreferences {
    // 9.3.x kept the preference in the store's UserDefaults.
    // Migrate it on first read from the store side; the host's
    // defaults never contained it, so the host simply sees the
    // shared value once the store has run (or the SideStore
    // default order until then).
    private static func migrateLegacyPreferenceIfNeeded() {
        var state = SharedAccountStorage.load()
        guard state.preferredAnisetteServer == nil,
              let legacy = UserDefaults.standard.string(forKey: "preferredAnisetteServerURL") else {
            return
        }
        state.preferredAnisetteServer = legacy
        if UserDefaults.standard.bool(forKey: "preferredAnisetteServerIsManual") {
            state.anisetteServerIsManual = true
        }
        SharedAccountStorage.save(state)
    }

    static var preferredServer: URL? {
        migrateLegacyPreferenceIfNeeded()
        return SharedAccountStorage.load().preferredAnisetteServer.flatMap { URL(string: $0) }
    }

    static var isManual: Bool {
        migrateLegacyPreferenceIfNeeded()
        return SharedAccountStorage.load().anisetteServerIsManual
    }

    /// One-time alignment (9.3.3): drop the auto-remembered
    /// server from before SideStore's priority was adopted.
    static func alignWithSideStoreOnce() {
        migrateLegacyPreferenceIfNeeded()
        var state = SharedAccountStorage.load()
        guard !state.anisettePriorityAligned else { return }
        state.anisettePriorityAligned = true
        if !state.anisetteServerIsManual {
            state.preferredAnisetteServer = nil
        }
        SharedAccountStorage.save(state)
    }
}

final class AnisetteClient {
    static let shared = AnisetteClient()

    private let session = URLSession(configuration: .default)

    private enum Keys {
        static let identity = "anisetteIdentityKey"
        static let adiPB = "anisetteADIPB"
        static let clientInfo = "anisetteProvisioningClientInfo"
    }

    private struct Identity {
        let bytes: Data // 16 random bytes
        var identifier: String { bytes.base64EncodedString() }
        var localUserID: String { SHA256.hash(data: bytes).map { String(format: "%02X", $0) }.joined() }
        var deviceID: String {
            bytes.withUnsafeBytes { raw in
                UUID(uuid: raw.load(as: uuid_t.self))
            }.uuidString
        }
        static func make() -> Identity {
            Identity(bytes: Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }))
        }
    }

    struct Server: Decodable {
        let name: String
        let url: String

        private enum CodingKeys: String, CodingKey {
            case name, url, address
        }

        init(name: String, url: String) {
            self.name = name
            self.url = url
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            // SideStore's list calls the field "address";
            // AltStore's called it "url". Accept both.
            if let address = try container.decodeIfPresent(String.self, forKey: .address) {
                url = address
            } else {
                url = try container.decode(String.self, forKey: .url)
            }
        }
    }

    /// SideStore's default anisette server
    /// (AppConstants.Anisette.Servers.defaultServerURL).
    static let defaultServerURL = URL(string: "https://ani.sidestore.io")!

    /// SideStore's server list source
    /// (AppConstants.Anisette.Servers.defaultSource).
    static let serverListURL = URL(string: "https://servers.sidestore.io/servers.json")!

    /// Hardcoded copy of the head of SideStore's published
    /// list, in list order, used if the list is unreachable.
    static let fallbackServers: [Server] = [
        Server(name: "SideStore", url: "https://ani.sidestore.io"),
        Server(name: "SideStore (.app)", url: "https://ani.sidestore.app"),
        Server(name: "SideStore (.zip)", url: "https://ani.sidestore.zip"),
        Server(name: "SideStore (.xyz)", url: "https://ani.846969.xyz"),
        Server(name: "SideStore (New)", url: "https://new.ani.sidestore.io"),
        Server(name: "jkcoxson", url: "https://mac-ani.jkcoxson.com"),
        Server(name: "jkcoxson (Windows ADI)", url: "https://ani.jkcoxson.com"),
        Server(name: "SideStore (Windows ADI)", url: "https://win.ani.sidestore.io"),
        Server(name: "nythepegasus", url: "https://ani.npeg.us"),
    ]

    /// Drops the cached identity + adi.pb so the next fetch provisions
    /// a fresh identity (recovery path if Apple rejects the data).
    func resetIdentity() {
        SharedAccountStorage.update {
            $0.anisetteIdentity = nil
            $0.anisetteADIPB = nil
            $0.anisetteClientInfo = nil
        }
        Keychain.remove(forKey: Keys.identity)
        Keychain.remove(forKey: Keys.adiPB)
        Keychain.remove(forKey: Keys.clientInfo)
    }

    func fetchServers() async -> [Server] {
        struct ListResponse: Decodable {
            var servers: [Server]
        }
        if let (data, _) = try? await session.data(from: Self.serverListURL),
           let list = try? JSONDecoder().decode(ListResponse.self, from: data),
           !list.servers.isEmpty {
            return list.servers
        }
        return Self.fallbackServers
    }

    func fetchAnisetteData() async throws -> ALTAnisetteData {
        AnisettePreferences.alignWithSideStoreOnce()
        // Fixed priority, the same as SideStore's: a manually
        // entered custom server if there is one, otherwise
        // SideStore's default (ani.sidestore.io), then
        // SideStore's published list in order. Success is
        // deliberately NOT remembered as a new preference —
        // that is what pinned the device to ani.jkcoxson.com
        // until 9.3.2 — and a failing preferred server falls
        // through to the list instead of failing outright.
        var candidates: [URL] = []
        if AnisettePreferences.isManual, let preferred = AnisettePreferences.preferredServer {
            candidates.append(preferred)
        } else {
            candidates.append(Self.defaultServerURL)
        }
        for server in await fetchServers() {
            if let url = URL(string: server.url), !candidates.contains(url) {
                candidates.append(url)
            }
        }
        var lastError: Error?
        for url in candidates {
            do {
                return try await fetchAnisetteData(from: url)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? AnisetteError.serverListUnavailable
    }

    func fetchAnisetteData(from serverURL: URL) async throws -> ALTAnisetteData {
        // 1. client_info
        struct ClientInfoResponse: Decodable {
            var clientInfo: String
            var userAgent: String
            private enum CodingKeys: String, CodingKey {
                case clientInfo = "client_info"
                case userAgent = "user_agent"
            }
        }
        let clientInfoURL = serverURL.appendingPathComponent("v3/client_info")
        let clientInfo: ClientInfoResponse
        do {
            let (data, response) = try await session.data(from: clientInfoURL)
            try checkHTTP(response, server: serverURL)
            clientInfo = try JSONDecoder().decode(ClientInfoResponse.self, from: data)
        } catch let error as AnisetteError {
            throw error
        } catch {
            throw AnisetteError.serverUnavailable(error.localizedDescription)
        }

        // 2. Cached identity + adi.pb for this client_info, else provision.
        let identity: Identity
        let adiPB: Data
        // The identity is shared between host and store: a
        // session token is issued to one machine identity, and
        // the other side presenting a different one looks like a
        // different machine to Apple. Legacy keychain values
        // (9.3.x, store-only) are migrated on first use.
        let shared = SharedAccountStorage.load()
        let cachedIdentity = shared.anisetteIdentity ?? Keychain.data(forKey: Keys.identity)
        let cachedADIPB = shared.anisetteADIPB ?? Keychain.data(forKey: Keys.adiPB)
        let cachedClientInfo = shared.anisetteClientInfo ?? Keychain.string(forKey: Keys.clientInfo)
        if let id = cachedIdentity,
           let pb = cachedADIPB,
           cachedClientInfo == clientInfo.clientInfo {
            identity = Identity(bytes: id)
            adiPB = pb
            if shared.anisetteIdentity == nil {
                SharedAccountStorage.update {
                    $0.anisetteIdentity = id
                    $0.anisetteADIPB = pb
                    $0.anisetteClientInfo = clientInfo.clientInfo
                }
            }
        } else {
            identity = Identity.make()
            adiPB = try await provision(against: serverURL, clientInfo: clientInfo.clientInfo, userAgent: clientInfo.userAgent, identity: identity)
            SharedAccountStorage.update {
                $0.anisetteIdentity = identity.bytes
                $0.anisetteADIPB = adiPB
                $0.anisetteClientInfo = clientInfo.clientInfo
            }
            Keychain.set(identity.bytes, forKey: Keys.identity)
            Keychain.set(adiPB, forKey: Keys.adiPB)
            Keychain.setString(clientInfo.clientInfo, forKey: Keys.clientInfo)
        }

        // 3. Headers
        let (machineID, oneTimePassword, routingInfo) = try await fetchHeaders(from: serverURL, identity: identity, adiPB: adiPB)

        // 4. Build ALTAnisetteData the way AltStore Classic does,
        //    including the Xcode -> akd device description rewrite.
        var deviceDescription = clientInfo.clientInfo
        if let regex = try? NSRegularExpression(pattern: #"com\.apple\.dt\.Xcode/[\d.]+"#) {
            deviceDescription = regex.stringByReplacingMatches(
                in: deviceDescription,
                range: NSRange(deviceDescription.startIndex..., in: deviceDescription),
                withTemplate: "com.apple.akd/1.0"
            )
        }

        return ALTAnisetteData(
            machineID: machineID,
            oneTimePassword: oneTimePassword,
            localUserID: identity.localUserID,
            routingInfo: routingInfo,
            deviceUniqueIdentifier: identity.deviceID,
            deviceSerialNumber: "C02LKHBBFD57",
            deviceDescription: deviceDescription,
            date: Date(),
            locale: Locale.current,
            timeZone: TimeZone.current
        )
    }

    // MARK: - Provisioning

    private func makeAnisetteRequest(for url: URL, clientInfo: String, userAgent: String, identity: Identity) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/x-xml-plist", forHTTPHeaderField: "Content-Type")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(clientInfo, forHTTPHeaderField: "X-Mme-Client-Info")
        request.setValue(identity.localUserID, forHTTPHeaderField: "X-Apple-I-MD-LU")
        request.setValue(identity.deviceID, forHTTPHeaderField: "X-Mme-Device-Id")
        request.setValue(Locale.current.identifier, forHTTPHeaderField: "X-Apple-Locale")
        request.setValue(TimeZone.current.abbreviation() ?? "JST", forHTTPHeaderField: "X-Apple-I-TimeZone")
        request.setValue(ISO8601DateFormatter().string(from: Date()), forHTTPHeaderField: "X-Apple-I-Client-Time")
        return request
    }

    private func sendPlist<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw AnisetteError.appleLookupFailed("HTTP \(http.statusCode)")
        }
        do {
            return try PropertyListDecoder().decode(T.self, from: data)
        } catch {
            throw AnisetteError.appleLookupFailed(error.localizedDescription)
        }
    }

    private func provision(against serverURL: URL, clientInfo: String, userAgent: String, identity: Identity) async throws -> Data {
        let plistEncoder = PropertyListEncoder()
        plistEncoder.outputFormat = .xml
        let jsonEncoder = JSONEncoder()

        // Look up Apple's provisioning URLs.
        struct LookupResponse: Decodable {
            struct URLs: Decodable {
                var midStartProvisioning: String
                var midFinishProvisioning: String
            }
            var urls: URLs
        }
        let lookupURL = URL(string: "https://gsa.apple.com/grandslam/GsService2/lookup")!
        let lookupRequest = makeAnisetteRequest(for: lookupURL, clientInfo: clientInfo, userAgent: userAgent, identity: identity)
        let lookup: LookupResponse = try await sendPlist(lookupRequest)
        guard let startURL = URL(string: lookup.urls.midStartProvisioning),
              let endURL = URL(string: lookup.urls.midFinishProvisioning) else {
            throw AnisetteError.appleLookupFailed("URLを構築できませんでした")
        }

        // WebSocket provisioning session with the anisette server.
        let socketURL = serverURL.appendingPathComponent("v3/provisioning_session")
        var socketRequest = URLRequest(url: socketURL)
        socketRequest.timeoutInterval = 30
        let socket = session.webSocketTask(with: socketRequest)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }

        struct Message: Decodable {
            var result: String
            var message: String?
            var cpim: String?
            var adi_pb: String?
        }

        while true {
            let wsMessage = try await socket.receive()
            guard case .string(let text) = wsMessage, let textData = text.data(using: .utf8) else {
                throw AnisetteError.invalidResponse("文字列以外のメッセージ")
            }
            let message = try JSONDecoder().decode(Message.self, from: textData)

            switch message.result {
            case "GiveIdentifier":
                struct IDMessage: Encodable { var identifier: String }
                let data = try jsonEncoder.encode(IDMessage(identifier: identity.identifier))
                try await socket.send(.string(String(decoding: data, as: UTF8.self)))

            case "GiveStartProvisioningData":
                var startRequest = makeAnisetteRequest(for: startURL, clientInfo: clientInfo, userAgent: userAgent, identity: identity)
                startRequest.httpMethod = "POST"
                struct Body: Encodable {
                    var Header: [String: String] = [:]
                    var Request: [String: String] = [:]
                }
                startRequest.httpBody = try plistEncoder.encode(Body())
                struct StartResponse: Decodable {
                    struct Inner: Decodable { var spim: String }
                    var Response: Inner
                }
                let startResponse: StartResponse = try await sendPlist(startRequest)
                struct StartMessage: Codable { var spim: String }
                let data = try jsonEncoder.encode(StartMessage(spim: startResponse.Response.spim))
                try await socket.send(.string(String(decoding: data, as: UTF8.self)))

            case "GiveEndProvisioningData":
                guard let cpim = message.cpim else {
                    throw AnisetteError.invalidResponse("cpimがありません")
                }
                var endRequest = makeAnisetteRequest(for: endURL, clientInfo: clientInfo, userAgent: userAgent, identity: identity)
                endRequest.httpMethod = "POST"
                struct Body: Encodable {
                    var Header: [String: String] = [:]
                    var Request: RequestBody
                    struct RequestBody: Encodable { var cpim: String }
                }
                endRequest.httpBody = try plistEncoder.encode(Body(Request: Body.RequestBody(cpim: cpim)))
                struct EndResponse: Decodable {
                    struct Inner: Decodable { var ptm: String; var tk: String }
                    var Response: Inner
                }
                let endResponse: EndResponse = try await sendPlist(endRequest)
                struct EndMessage: Codable { var ptm: String; var tk: String }
                let data = try jsonEncoder.encode(EndMessage(ptm: endResponse.Response.ptm, tk: endResponse.Response.tk))
                try await socket.send(.string(String(decoding: data, as: UTF8.self)))

            case "ProvisioningSuccess":
                guard let adiPB = message.adi_pb, let adiPBData = adiPB.data(using: .utf8) else {
                    throw AnisetteError.invalidResponse("adi_pbがありません")
                }
                return adiPBData

            default:
                throw AnisetteError.invalidResponse(message.message ?? message.result)
            }
        }
    }

    // MARK: - Headers

    private func fetchHeaders(from serverURL: URL, identity: Identity, adiPB: Data) async throws -> (machineID: String, oneTimePassword: String, routingInfo: UInt64) {
        let headersURL = serverURL.appendingPathComponent("v3/get_headers")
        var request = URLRequest(url: headersURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        struct Body: Encodable {
            var identifier: String
            var adi_pb: String
        }
        request.httpBody = try JSONEncoder().encode(Body(
            identifier: identity.identifier,
            adi_pb: String(decoding: adiPB, as: UTF8.self)
        ))

        struct Response: Decodable {
            var result: String?
            var message: String?
            var machineID: String?
            var oneTimePassword: String?
            var routingInfo: String?
            private enum CodingKeys: String, CodingKey {
                case result, message
                case machineID = "X-Apple-I-MD-M"
                case oneTimePassword = "X-Apple-I-MD"
                case routingInfo = "X-Apple-I-MD-RINFO"
            }
        }

        let (data, urlResponse) = try await session.data(for: request)
        try checkHTTP(urlResponse, server: serverURL)
        let response = try JSONDecoder().decode(Response.self, from: data)
        if response.result == "GetHeadersError" {
            throw AnisetteError.invalidResponse(response.message ?? "GetHeadersError")
        }
        guard let machineID = response.machineID,
              let oneTimePassword = response.oneTimePassword,
              let routingInfoString = response.routingInfo,
              let routingInfo = UInt64(routingInfoString) else {
            throw AnisetteError.invalidResponse("ヘッダーが不足しています")
        }
        return (machineID, oneTimePassword, routingInfo)
    }

    private func checkHTTP(_ response: URLResponse, server: URL) throws {
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw AnisetteError.serverUnavailable("\(server.host ?? "") HTTP \(http.statusCode)")
        }
    }
}
