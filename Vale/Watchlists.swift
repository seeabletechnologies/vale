import Combine
import CoreGraphics
import Foundation
import Security

// Trakt and Simkl watchlists, shared by the iPhone and Apple TV apps.
//
// Both services sign in with a device code: Vale shows a short code, the person approves it on
// their phone or computer, and Vale receives a token. Tokens live in the Keychain. The fetched
// lists are only a cache, so they can be rebuilt at any time.

// MARK: Keys

/// Set public client IDs in the build configuration. See README for registration.
enum WatchKeys {
    private static func clientID(_ key: String) -> String {
        let value = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.clean ?? ""
        return value.hasPrefix("$(") ? "" : value
    }
    static let trakt = clientID("ValeTraktClientID")
    static let simkl = clientID("ValeSimklClientID")
    static let redirect = "https://vale.seeabletechnologies.co.uk/"
    static var all: [WatchService: String] { [.trakt: trakt, .simkl: simkl] }
}

enum WatchService: String, Codable, CaseIterable, Identifiable {
    case trakt, simkl
    var id: String { rawValue }
    var name: String { self == .trakt ? "Trakt" : "Simkl" }
    var listName: String { self == .trakt ? "Trakt Watchlist" : "Simkl Plan to Watch" }
    var syncExplanation: String {
        switch self {
        case .trakt:
            return
                "Future My List changes will add and remove titles on your Trakt Watchlist. Existing saves stay where they are."
        case .simkl:
            return
                "Requires Simkl PRO or VIP. Approve write access to create or reuse private Vale (Movies) and Vale (TV) lists. Future My List changes sync with these lists. Plan to Watch and watch history stay read-only."
        }
    }
    var site: String { self == .trakt ? "trakt.tv" : "simkl.com" }
}

/// Permission belongs to a specific Keychain sign-in. A new sign-in is always read-only.
enum WatchTarget: Codable, Equatable {
    case trakt
    case simkl(movies: Int, tv: Int)
}

struct WatchToken: Codable, Equatable {
    var access: String
    var refresh: String
    var expires: Date
    var target: WatchTarget?
    var accountID: Int?
    var scope: String?
    // Renew a day early so a token never runs out in the middle of a session.
    var stale: Bool { expires.timeIntervalSinceNow < 86_400 }
}

struct DeviceCode: Equatable {
    var device: String
    var user: String
    var page: String
    // Opens the approval page with the code already filled in, where the service supports it.
    var direct: String
    var interval: Double
    var expires: Date
}

struct WatchList: Codable, Equatable, Identifiable {
    var service: WatchService
    var user = ""
    var items: [Show] = []
    var stamps: [String: String] = [:]
    var checked: Date?
    var target: WatchTarget?
    var custom: [Show]?
    var editable: [Show] {
        switch target {
        case .trakt: return items
        case .simkl: return custom ?? []
        case nil: return []
        }
    }
    var id: String { service.rawValue }
    func contains(_ id: String) -> Bool { items.contains { $0.id == id } }
    // Keep cached entries small. Full details load when a title opens.
    static func entry(_ show: Show) -> Show {
        Show(
            id: show.id, name: show.name, type: show.type, poster: show.poster, background: show.background,
            logo: show.logo, year: show.year)
    }
}

/// The token no longer works and could not be renewed: the person has to sign in again.
struct WatchSignedOut: LocalizedError {
    let service: WatchService
    var errorDescription: String? {
        "Your \(service.name) sign-in has expired. Connect \(service.name) again in Settings."
    }
}

enum WatchPoll: Equatable {
    case pending, slower
    case done(WatchToken)
}

// MARK: Transport and storage

protocol WatchTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct WatchHTTP: WatchTransport {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.httpCookieStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, reply) = try await Self.session.data(for: request)
        guard let http = reply as? HTTPURLResponse else { throw Problem("No response from the server.") }
        return (data, http)
    }
}

protocol TokenVault {
    func read(_ key: String) -> WatchToken?
    func write(_ token: WatchToken?, _ key: String)
}

struct KeychainVault: TokenVault {
    var service = "com.seeableapps.vale.watchlists"
    private func query(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }
    func read(_ key: String) -> WatchToken? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(WatchToken.self, from: data)
    }
    func write(_ token: WatchToken?, _ key: String) {
        guard let token else {
            SecItemDelete(query(key) as CFDictionary)
            return
        }
        guard let data = try? JSONEncoder().encode(token) else { return }
        var q = query(key)
        let update = [kSecValueData as String: data] as CFDictionary
        guard SecItemUpdate(q as CFDictionary, update) == errSecItemNotFound else { return }
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}

final class MemoryVault: TokenVault {
    private var tokens = [String: WatchToken]()
    func read(_ key: String) -> WatchToken? { tokens[key] }
    func write(_ token: WatchToken?, _ key: String) { tokens[key] = token }
}

// MARK: Client

/// One service's API. Every call is a single request, so the caller decides when to sync.
struct WatchClient {
    let service: WatchService
    let clientID: String
    var transport: WatchTransport = WatchHTTP()
    var version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"

    private var api: String { service == .trakt ? "https://api.trakt.tv" : "https://api.simkl.com" }
    private var auth: String { service == .trakt ? "https://auth.trakt.tv" : "https://api.simkl.com" }

    func request(
        _ base: String, _ path: String, method: String = "GET", token: String? = nil, json: Any? = nil,
        form: [String: String]? = nil, query: [URLQueryItem] = []
    ) throws -> URLRequest {
        guard var parts = URLComponents(string: base + path) else { throw Problem("Invalid address.") }
        var items = query
        // Simkl asks every request to name the app.
        if service == .simkl {
            items += [
                .init(name: "client_id", value: clientID), .init(name: "app-name", value: "vale"),
                .init(name: "app-version", value: version),
            ]
        }
        if !items.isEmpty { parts.queryItems = items }
        guard let url = parts.url else { throw Problem("Invalid address.") }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        r.httpMethod = method
        r.setValue("Vale/\(version)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if service == .trakt {
            r.setValue(clientID, forHTTPHeaderField: "trakt-api-key")
            r.setValue("2", forHTTPHeaderField: "trakt-api-version")
        } else {
            r.setValue(clientID, forHTTPHeaderField: "simkl-api-key")
        }
        if let token { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let json {
            r.httpBody = try JSONSerialization.data(withJSONObject: json)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if let form {
            var encoded = URLComponents()
            encoded.queryItems = form.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // URLComponents leaves + alone inside values, but a form body reads it as a space.
            let text = (encoded.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
            r.httpBody = Data(text.utf8)
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    private func call(_ r: URLRequest) async throws -> (body: Any?, reply: HTTPURLResponse) {
        let (data, reply) = try await transport.send(r)
        return (data.isEmpty ? nil : try? JSONSerialization.jsonObject(with: data), reply)
    }

    /// Sends a signed-in API request and turns common failures into messages.
    private func signed(
        _ path: String, method: String = "GET", token: WatchToken, json: Any? = nil, query: [URLQueryItem] = []
    ) async throws -> (body: Any?, reply: HTTPURLResponse) {
        let answer = try await call(
            request(api, path, method: method, token: token.access, json: json, query: query))
        switch answer.reply.statusCode {
        case 200..<300: return answer
        case 401: throw WatchSignedOut(service: service)
        case 403:
            throw Problem(
                "\(service.name) didn’t allow this. Disconnect \(service.name) in Settings and connect again.")
        case 420:
            throw Problem("Your Trakt watchlist is full. Remove some titles on trakt.tv, then try again.")
        case 429: throw Problem("\(service.name) is busy. Try again in a minute.")
        default: throw Problem("\(service.name) did not respond (\(answer.reply.statusCode)). Try again later.")
        }
    }

    // MARK: Sign in

    func start(write: Bool = false) async throws -> DeviceCode {
        let r =
            service == .trakt
            ? try request(auth, "/oauth/device/code", method: "POST", json: ["client_id": clientID])
            : try request(
                auth, "/oauth2/device", method: "POST",
                form: ["client_id": clientID, "scope": write ? "media:read media:write" : "media:read"])
        let (body, reply) = try await call(r)
        let o = body as? JSON ?? [:]
        let page = o.str("verification_url").or(o.str("verification_uri"))
        guard reply.statusCode == 200, !o.str("device_code").isEmpty, !o.str("user_code").isEmpty, page.web != nil
        else {
            throw Problem(
                [401, 403].contains(reply.statusCode)
                    ? "\(service.name) didn’t accept this copy of Vale. Check the client ID."
                    : "Couldn’t reach \(service.name). Check your connection and try again.")
        }
        let interval = (o["interval"] as? NSNumber)?.doubleValue ?? 5
        let life = (o["expires_in"] as? NSNumber)?.doubleValue ?? 600
        let direct = o.str("verification_uri_complete")
        return DeviceCode(
            device: o.str("device_code"), user: o.str("user_code"), page: page,
            direct: direct.web != nil ? direct : page, interval: max(interval, 1),
            expires: Date().addingTimeInterval(life))
    }

    func poll(_ code: DeviceCode) async throws -> WatchPoll {
        let r =
            service == .trakt
            ? try request(
                auth, "/oauth/device/token", method: "POST", json: ["code": code.device, "client_id": clientID])
            : try request(
                auth, "/oauth2/token", method: "POST",
                form: [
                    "grant_type": "urn:ietf:params:oauth:grant-type:device_code", "client_id": clientID,
                    "device_code": code.device,
                ])
        let (body, reply) = try await call(r)
        if reply.statusCode == 200, let token = Self.token(body) { return .done(token) }
        let error = (body as? JSON)?.str("error") ?? ""
        switch (reply.statusCode, error) {
        case (429, _), (_, "slow_down"): return .slower
        case (400, "expired_token"), (410, _): throw Problem("The code has expired. Try again.")
        case (418, _), (_, "access_denied"): throw Problem("The request was declined on \(service.site).")
        case (404, _), (409, _): throw Problem("This code can’t be used again. Try again for a new code.")
        case (400, _): return .pending
        case (401, _): throw Problem("\(service.name) didn’t accept this copy of Vale. Check the client ID.")
        default: throw Problem("\(service.name) did not respond (\(reply.statusCode)).")
        }
    }

    static func token(_ body: Any?, keeping old: String = "") -> WatchToken? {
        guard let o = body as? JSON, !o.str("access_token").isEmpty else { return nil }
        // Count from this device's clock, less an hour, in case it runs ahead of the server's.
        let life = (o["expires_in"] as? NSNumber)?.doubleValue ?? 86_400
        return WatchToken(
            access: o.str("access_token"), refresh: o.str("refresh_token").or(old),
            expires: Date().addingTimeInterval(max(life - 3600, 600)), scope: o["scope"] as? String)
    }

    /// Trakt refresh tokens work once, so always keep the pair this returns.
    func refresh(_ token: WatchToken) async throws -> WatchToken {
        guard !token.refresh.isEmpty else { throw WatchSignedOut(service: service) }
        let r =
            service == .trakt
            ? try request(
                auth, "/oauth/token", method: "POST",
                json: [
                    "refresh_token": token.refresh, "client_id": clientID, "redirect_uri": WatchKeys.redirect,
                    "grant_type": "refresh_token",
                ])
            : try request(
                auth, "/oauth2/token", method: "POST",
                form: ["grant_type": "refresh_token", "client_id": clientID, "refresh_token": token.refresh])
        let (body, reply) = try await call(r)
        if reply.statusCode == 200, var fresh = Self.token(body, keeping: token.refresh) {
            fresh.accountID = token.accountID
            fresh.scope = fresh.scope ?? token.scope
            fresh.target = token.target
            return fresh
        }
        if [400, 401, 403].contains(reply.statusCode) { throw WatchSignedOut(service: service) }
        throw Problem("Couldn’t reach \(service.name). Try again later.")
    }

    func revoke(_ token: WatchToken) async {
        let r =
            service == .trakt
            ? try? request(
                auth, "/oauth/revoke", method: "POST", json: ["token": token.access, "client_id": clientID])
            : try? request(auth, "/oauth2/revoke", method: "POST", form: ["token": token.refresh.or(token.access)])
        if let r { _ = try? await call(r) }
    }

    func username(_ token: WatchToken) async -> String {
        guard let answer = try? await signed("/users/settings", token: token) else { return "" }
        let user = (answer.body as? JSON)?.obj("user") ?? [:]
        return service == .trakt ? user.str("username").or(user.str("name")) : user.str("name")
    }

    private var invalid: Problem { Problem("\(service.name) sent an invalid list. Try again.") }

    func simklAccount(_ token: WatchToken) async throws -> (id: Int, name: String) {
        let answer = try await signed("/users/settings", token: token)
        guard let settings = answer.body as? JSON, let id = Int(settings.obj("account").str("id")), id > 0
        else { throw invalid }
        return (id, settings.obj("user").str("name"))
    }

    // MARK: Lists

    /// Small timestamps that say whether the watchlist changed since the last check.
    func activity(_ token: WatchToken) async throws -> [String: String] {
        let answer = try await signed(
            service == .trakt ? "/sync/last_activities" : "/sync/activities", token: token)
        guard let o = answer.body as? JSON else { throw Problem("\(service.name) sent an unexpected reply.") }
        var stamps = [String: String]()
        if service == .trakt {
            for type in ["movies", "shows"] {
                guard let group = o[type] as? JSON,
                    group["watchlisted_at"] is String || group["watchlisted_at"] is NSNull
                else { throw invalid }
                stamps[type] = group.str("watchlisted_at")
            }
        } else {
            guard !o.str("all").isEmpty, Self.simklTypes.contains(where: { o[$0] is JSON }) else { throw invalid }
            stamps["all"] = o.str("all")
            stamps["custom"] = o.obj("custom_lists").obj("lists").str("all")
            for type in Self.simklTypes {
                for bucket in Self.simklBuckets + ["removed_from_list"] {
                    stamps[type + "." + bucket] = o.obj(type).str(bucket)
                }
            }
        }
        return stamps
    }
    static let simklTypes = ["tv_shows", "anime", "movies"]
    static let simklBuckets = ["plantowatch", "watching", "completed", "hold", "dropped"]

    /// Brings a list up to date. Simkl asks apps to fetch only what changed, so a list that
    /// has been fetched before is updated from a delta.
    func update(_ old: WatchList, token: WatchToken) async throws -> WatchList {
        let stamps = try await activity(token)
        var list = old
        let since = old.stamps["all"] ?? ""
        if service == .trakt {
            if old.checked == nil || stamps != old.stamps { list.items = try await traktList(token) }
        } else if old.checked == nil || since.isEmpty {
            list.items = try await simklFull(token)
        } else if stamps["all"] != since {
            func moved(_ buckets: [String]) -> Bool {
                Self.simklTypes.contains { t in
                    buckets.contains { stamps[t + "." + $0] != old.stamps[t + "." + $0] }
                }
            }
            if moved(Self.simklBuckets) {
                list.items = try await simklDelta(list.items, since: since, token: token)
            }
            if moved(["removed_from_list"]) {
                let keep = try await simklIDs(token)
                list.items.removeAll { !keep.contains($0.id) }
            }
        }
        if case .simkl(let movies, let tv) = token.target,
            list.custom == nil || old.target != token.target || stamps["custom"] != old.stamps["custom"]
                || (stamps["custom"] == "" && stamps["all"] != since)
        {
            let films = try await customItems(movies, media: "movies", token: token)
            let shows = try await customItems(tv, media: "tv", token: token)
            list.custom = (films + shows).unique()
        }
        list.target = token.target
        // Keep the new timestamps only once every fetch has worked.
        list.stamps = stamps
        list.checked = Date()
        return list
    }

    private func traktList(_ token: WatchToken) async throws -> [Show] {
        var found = [(added: String, show: Show)]()
        for type in ["movies", "shows"] {
            var page = 1
            var pages = 1
            while page <= pages {
                let answer = try await signed(
                    "/sync/watchlist/\(type)/added/desc", token: token,
                    query: [.init(name: "page", value: String(page)), .init(name: "limit", value: "100")])
                guard let rows = answer.body as? [JSON] else { throw invalid }
                if let count = answer.reply.value(forHTTPHeaderField: "X-Pagination-Page-Count") {
                    guard let n = Int(count), (0...1000).contains(n),
                        n >= page || (page == 1 && n == 0 && rows.isEmpty)
                    else { throw invalid }
                    pages = n
                }
                for row in rows {
                    guard let item = row[type == "movies" ? "movie" : "show"] as? JSON,
                        !item.obj("ids").isEmpty
                    else { throw invalid }
                    guard let show = Self.listed(item, type: type == "movies" ? "movie" : "series") else {
                        continue
                    }
                    found.append((row.str("listed_at"), show))
                }
                page += 1
            }
        }
        // ISO 8601 times in UTC sort as text. Newest first, as on trakt.tv.
        return found.sorted { $0.added > $1.added }.map(\.show).unique()
    }

    // Simkl documents {} as the empty result. Reject error objects, missing IDs and bad buckets.
    private func simklGroups(_ body: Any?) throws -> [(String, [JSON])] {
        let keys = ["movies", "shows", "anime"]
        guard let o = body as? JSON, o["error"] == nil, o.isEmpty || keys.contains(where: { o[$0] != nil })
        else { throw invalid }
        return try keys.filter { o[$0] != nil }.map { key in
            let kind = key == "movies" ? "movie" : "show"
            guard let rows = o[key] as? [JSON], rows.allSatisfy({ !$0.obj(kind).obj("ids").isEmpty }) else {
                throw invalid
            }
            return (key, rows)
        }
    }

    private func simklRows(_ body: Any?) throws -> [(status: String, added: String, show: Show)] {
        var rows = [(status: String, added: String, show: Show)]()
        for (group, items) in try simklGroups(body) {
            let kind = group == "movies" ? "movie" : "show"
            for row in items {
                guard Self.simklBuckets.contains(row.str("status")) else { throw invalid }
                let film = group == "movies" || row.str("anime_type") == "movie"
                guard let show = Self.listed(row.obj(kind), type: film ? "movie" : "series") else { continue }
                rows.append((row.str("status"), row.str("added_to_watchlist_at"), show))
            }
        }
        return rows
    }

    private func simklFull(_ token: WatchToken) async throws -> [Show] {
        let answer = try await signed("/sync/all-items/all/plantowatch", token: token)
        return try simklRows(answer.body).sorted { $0.added > $1.added }.map(\.show).unique()
    }

    private func simklDelta(_ items: [Show], since: String, token: WatchToken) async throws -> [Show] {
        let answer = try await signed(
            "/sync/all-items", token: token, query: [.init(name: "date_from", value: since)])
        var items = items
        for row in try simklRows(answer.body) {
            items.removeAll { $0.id == row.show.id }
            if row.status == "plantowatch" { items.insert(row.show, at: 0) }
        }
        return items
    }

    private func simklIDs(_ token: WatchToken) async throws -> Set<String> {
        let answer = try await signed(
            "/sync/all-items/all/plantowatch", token: token, query: [.init(name: "extended", value: "ids_only")])
        return Set(
            try simklGroups(answer.body).flatMap { group, rows in
                rows.map { row in row.obj(group == "movies" ? "movie" : "show").obj("ids").str("imdb") }
            })
    }

    /// Vale identifies titles by IMDb ID, so titles without one are left out.
    static func listed(_ o: JSON, type: String) -> Show? {
        let imdb = o.obj("ids").str("imdb").clean
        guard imdb.range(of: "^tt[0-9]{5,10}$", options: .regularExpression) != nil else { return nil }
        return Show(
            id: imdb, name: o.str("title").or(imdb), type: type,
            poster: "https://images.metahub.space/poster/medium/\(imdb)/img",
            background: "https://images.metahub.space/background/medium/\(imdb)/img", year: o.str("year"))
    }

    // Simkl Plan to Watch is part of watch history. Only write to dedicated private lists.
    private func pages(_ path: String, key: String, token: WatchToken, media: String? = nil) async throws -> [JSON]
    {
        var page = 1
        var total = 1
        var rows = [JSON]()
        repeat {
            try Task.checkCancellation()
            let answer = try await signed(
                path, token: token,
                query: [
                    .init(name: "limit", value: "500"), .init(name: "page", value: String(page)),
                ])
            guard let body = answer.body as? JSON, let items = body[key] as? [JSON] else {
                throw Problem("Can’t access private lists. Simkl two-way sync requires PRO or VIP.")
            }
            let pagination = body.obj("pagination")
            guard Int(pagination.str("page")) == page, let n = Int(pagination.str("total_pages")),
                n <= 20, n >= page || (page == 1 && n == 0 && items.isEmpty)
            else { throw invalid }
            if let media {
                guard body.str("media_type") == media, body.str("privacy") == "private",
                    body.str("type") == "regular", path == "/lists/" + body.str("id")
                else { throw Problem("The Vale list changed. Turn Simkl two-way sync off and reconnect it.") }
            }
            total = n
            rows += items
            page += 1
        } while page <= total
        return rows
    }

    func prepareSimkl(_ token: WatchToken, validate: @MainActor () throws -> Void) async throws -> WatchTarget {
        guard let user = token.accountID, token.scope?.split(separator: " ").contains("media:write") == true else {
            throw Problem("Approve write access in Simkl to enable two-way sync.")
        }
        let index = try await pages("/lists/user/\(user)", key: "lists", token: token)
        func destination(_ name: String, _ media: String) async throws -> Int {
            let matches = index.filter { $0.str("name") == name && $0.str("media_type") == media }
            let list: JSON
            if let candidate = matches.first {
                guard matches.count == 1, candidate.str("role") == "owner" else { throw invalid }
                list = candidate
            } else {
                try await validate()
                let result = try await signed(
                    "/lists", method: "POST", token: token,
                    json: ["name": name, "media_type": media, "privacy": "private"])
                guard let created = result.body as? JSON else { throw invalid }
                list = created
            }
            guard let id = Int(list.str("id")), id > 0, list.str("privacy") == "private",
                list.str("media_type") == media, list.str("type") == "regular"
            else { throw Problem("Check that \(name) is a private, regular Simkl list and try again.") }
            return id
        }
        let movies = try await destination("Vale (Movies)", "movies")
        let tv = try await destination("Vale (TV)", "tv")
        guard movies != tv else { throw invalid }
        return .simkl(movies: movies, tv: tv)
    }

    private func customItems(_ id: Int, media: String, token: WatchToken) async throws -> [Show] {
        let rows = try await pages("/lists/\(id)", key: "items", token: token, media: media)
        return try rows.compactMap { item in
            guard !item.obj("ids").isEmpty else { throw invalid }
            return Self.listed(item, type: media == "tv" ? "series" : "movie")
        }
    }

    func change(_ show: Show, add: Bool, token: WatchToken) async throws {
        let path: String
        switch (service, token.target) {
        case (.trakt, .trakt): path = "/sync/watchlist"
        case (.simkl, .simkl(let movies, let tv)):
            guard token.scope?.split(separator: " ").contains("media:write") == true else {
                throw Problem("Simkl write access has expired. Enable two-way sync again.")
            }
            path = "/lists/\(show.series ? tv : movies)/items"
        default: throw Problem("Two-way sync is off.")
        }
        let kind = show.series ? "shows" : "movies"
        let answer = try await signed(
            path + (add ? "" : "/remove"), method: "POST", token: token,
            json: [kind: [["ids": ["imdb": show.id]]]])
        guard let body = answer.body as? JSON else { throw invalid }
        let action = add ? "added" : "deleted"
        func count(_ key: String) -> Int? {
            if service == .simkl { return body[key] as? Int }
            return body.obj(key)[kind] as? Int
        }
        guard count(action) == 1 || (add && count("existing") == 1) else {
            throw Problem("\(service.name) couldn’t update “\(show.name)”. Refresh the list and try again.")
        }
    }
}

struct WatchRow: Identifiable {
    let name: String
    let items: [Show]
    var id: String { name }
}

// MARK: Lists for the open profile

@MainActor final class Watchlists: ObservableObject {
    @Published private(set) var lists: [WatchList] = []
    private(set) var owner: String
    private(set) var allowed = true
    private let vault: TokenVault
    private let transport: WatchTransport
    private let ids: [WatchService: String]
    private let folder: URL?
    private var sessions = [String: Int]()
    private var refreshing = [String: Task<WatchToken, Error>]()
    private var syncing: Task<String?, Never>?
    private var checked: Date?

    init(
        owner: String, allowed: Bool = true, vault: TokenVault = KeychainVault(),
        transport: WatchTransport = WatchHTTP(), ids: [WatchService: String] = WatchKeys.all,
        folder: URL? = Watchlists.cacheFolder
    ) {
        self.owner = owner
        self.allowed = allowed
        self.vault = vault
        self.transport = transport
        self.ids = ids
        self.folder = folder
        load()
    }
    static var preview: Watchlists { Watchlists(owner: "preview", vault: MemoryVault(), folder: nil) }
    nonisolated static var cacheFolder: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Watchlists", isDirectory: true)
    }
    nonisolated static func file(_ owner: String, in folder: URL?) -> URL? {
        let name = String(
            owner.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" })
        return folder?.appendingPathComponent(name + ".json")
    }
    nonisolated static func slot(_ service: WatchService, _ owner: String) -> String {
        service.rawValue + "." + owner
    }

    func available(_ service: WatchService) -> Bool { !(ids[service] ?? "").isEmpty }
    var anyAvailable: Bool { WatchService.allCases.contains(where: available) }
    var accountsTitle: String { WatchService.allCases.filter(available).map(\.name).joined(separator: " & ") }
    func list(_ service: WatchService) -> WatchList? { lists.first { $0.service == service } }
    func contains(_ show: Show) -> Bool { lists.contains { $0.contains(show.id) } }
    var shows: [Show] { rows.flatMap(\.items).unique() }
    func client(_ service: WatchService) -> WatchClient {
        WatchClient(service: service, clientID: ids[service] ?? "", transport: transport)
    }

    /// Switches to another person's lists. A service counts as connected while its token exists.
    func open(owner: String, allowed: Bool) {
        guard owner != self.owner || allowed != self.allowed else { return }
        syncing?.cancel()
        syncing = nil
        checked = nil
        self.owner = owner
        self.allowed = allowed
        load()
    }

    private func load() {
        guard allowed else {
            lists = []
            return
        }
        let cached =
            Self.file(owner, in: folder).flatMap { try? Data(contentsOf: $0) }.flatMap {
                try? JSONDecoder().decode([WatchList].self, from: $0)
            } ?? []
        lists = WatchService.allCases.compactMap { service in
            guard available(service), let token = vault.read(Self.slot(service, owner)) else { return nil }
            var list = cached.first { $0.service == service } ?? WatchList(service: service)
            if list.target != token.target { list.custom = nil }
            list.target = token.target
            if token.target == nil { list.custom = nil }
            return list
        }
    }

    private func save() {
        guard let url = Self.file(owner, in: folder) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(lists).write(to: url, options: .atomic)
    }

    // Ignores results that arrive after a profile switch or a disconnect.
    private func replace(_ list: WatchList, owner: String) {
        guard owner == self.owner, let i = lists.firstIndex(where: { $0.service == list.service }), lists[i] != list
        else { return }
        lists[i] = list
        save()
    }

    /// A deleted TV profile takes its sign-ins with it.
    static func forget(owner: String, vault: TokenVault = KeychainVault(), folder: URL? = cacheFolder) {
        for service in WatchService.allCases { vault.write(nil, slot(service, owner)) }
        if let url = file(owner, in: folder) { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Tokens

    private func invalidate(_ slot: String) {
        sessions[slot, default: 0] += 1
        refreshing.removeValue(forKey: slot)?.cancel()
    }

    private func token(_ service: WatchService, owner: String, renew: Bool = false) async throws -> WatchToken {
        let slot = Self.slot(service, owner)
        guard let current = vault.read(slot) else { throw WatchSignedOut(service: service) }
        if let running = refreshing[slot] { return try await running.value }
        if !renew && !current.stale { return current }
        let client = client(service)
        let version = sessions[slot]
        // Commit once, inside the shared task. Check the vault too, since a deleted profile may be inactive.
        let task = Task {
            let fresh = try await client.refresh(current)
            try Task.checkCancellation()
            guard sessions[slot] == version, vault.read(slot) == current else { throw CancellationError() }
            vault.write(fresh, slot)
            guard vault.read(slot) == fresh else { throw Problem("Couldn’t save the renewed sign-in.") }
            return fresh
        }
        refreshing[slot] = task
        defer { if sessions[slot] == version { refreshing[slot] = nil } }
        return try await task.value
    }

    private func authorised<T>(
        _ service: WatchService, owner: String, _ work: (WatchToken) async throws -> T
    ) async throws -> T {
        let slot = Self.slot(service, owner)
        let version = sessions[slot]
        func validate() throws {
            try Task.checkCancellation()
            guard owner == self.owner, allowed, sessions[slot] == version, vault.read(slot) != nil
            else { throw CancellationError() }
        }
        var previous: WatchToken?
        for attempt in 0...1 {
            try validate()
            do {
                let access = try await token(
                    service, owner: owner, renew: attempt == 1 && previous == vault.read(slot))
                try validate()
                previous = access
                let result = try await work(access)
                try validate()
                return result
            } catch let error as WatchSignedOut {
                try validate()
                if attempt == 1 || previous == nil {
                    drop(service, owner: owner)
                    throw error
                }
            }
        }
        throw WatchSignedOut(service: service)
    }

    private func drop(_ service: WatchService, owner: String) {
        let slot = Self.slot(service, owner)
        invalidate(slot)
        vault.write(nil, slot)
        guard owner == self.owner else { return }
        lists.removeAll { $0.service == service }
        save()
    }

    // MARK: Connect

    /// Fetch a complete first snapshot before replacing any working account or showing success.
    @discardableResult
    func connect(_ service: WatchService, token: WatchToken, write: Bool = false) async throws -> String {
        let owner = self.owner
        let slot = Self.slot(service, owner)
        let version = sessions[slot]
        let client = client(service)
        let previous = vault.read(slot)
        func validate() throws {
            try Task.checkCancellation()
            guard allowed, owner == self.owner, sessions[slot] == version, available(service)
            else { throw CancellationError() }
        }
        try validate()
        var credential = token
        credential.target = nil
        let name: String
        if service == .simkl {
            let account = try await client.simklAccount(token)
            credential.accountID = account.id
            name = account.name
            if write {
                try validate()
                guard previous?.accountID == account.id else {
                    throw Problem("Approve the same Simkl account you connected for reading.")
                }
                credential.target = try await client.prepareSimkl(credential, validate: validate)
            }
        } else {
            name = await client.username(token)
        }
        try validate()
        let fresh = try await client.update(WatchList(service: service, user: name), token: credential)
        try validate()
        invalidate(slot)
        vault.write(credential, slot)
        guard vault.read(slot) == credential else { throw Problem("Couldn’t save the sign-in. Try again.") }
        lists.removeAll { $0.service == service }
        lists.append(fresh)
        lists.sort { $0.service == .trakt && $1.service == .simkl }
        save()
        return name
    }

    /// Simkl requires a separate write grant, so only its sign-in flow can enable writes.
    func setTwoWay(_ service: WatchService, enabled: Bool) throws {
        let slot = Self.slot(service, owner)
        guard allowed, var item = list(service), var token = vault.read(slot), !enabled || service == .trakt
        else { throw Problem("Connect the account first.") }
        guard refreshing[slot] == nil else { throw Problem("Please wait for sign-in to refresh and try again.") }
        token.target = enabled ? .trakt : nil
        invalidate(slot)
        vault.write(token, slot)
        guard vault.read(slot) == token else { throw Problem("Couldn’t save your sync preference.") }
        item.target = token.target
        item.custom = nil
        replace(item, owner: owner)
    }

    func disconnect(_ service: WatchService) {
        if let token = vault.read(Self.slot(service, owner)) {
            let client = client(service)
            Task { await client.revoke(token) }
        }
        drop(service, owner: owner)
    }

    // MARK: Sync

    /// Checks each connected list. Runs when the app opens or a list is shown, never on a timer.
    /// Returns a message worth showing: a lapsed sign-in always, other failures only when forced.
    func sync(force: Bool = false) async -> String? {
        if let syncing { return await syncing.value }
        guard !lists.isEmpty else { return nil }
        if !force, let checked, Date().timeIntervalSince(checked) < 60 { return nil }
        let owner = self.owner
        let task = Task { () -> String? in
            var problem: String?
            for list in lists {
                do {
                    let client = client(list.service)
                    var fresh = try await authorised(list.service, owner: owner) {
                        try await client.update(list, token: $0)
                    }
                    if fresh.user.isEmpty, let token = vault.read(Self.slot(list.service, owner)) {
                        fresh.user = await client.username(token)
                    }
                    guard !Task.isCancelled, self.list(list.service) == list else { continue }
                    replace(fresh, owner: owner)
                } catch is CancellationError {
                    continue
                } catch let error as WatchSignedOut {
                    problem = error.localizedDescription
                } catch {
                    if force && problem == nil && !Task.isCancelled { problem = error.localizedDescription }
                }
            }
            // Clear this before anyone waiting on the result resumes.
            if owner == self.owner && !Task.isCancelled {
                syncing = nil
                checked = Date()
            }
            return problem
        }
        syncing = task
        return await task.value
    }

    /// An imported, read-only title is still available to save locally.
    func editableContains(_ show: Show) -> Bool {
        lists.contains { list in list.editable.contains { $0.id == show.id } }
    }

    var rows: [WatchRow] {
        lists.flatMap { list in
            var result = [WatchRow(name: list.service.listName, items: list.items)]
            if case .simkl = list.target, let custom = list.custom {
                result.append(WatchRow(name: "Simkl • Vale", items: custom))
            }
            return result
        }
    }

    func add(_ show: Show) async -> String? { await change(show, add: true) }
    func remove(_ show: Show) async -> String? { await change(show, add: false) }

    private func change(_ show: Show, add: Bool) async -> String? {
        guard allowed, show.id.hasPrefix("tt") else { return nil }
        let owner = self.owner
        var problem: String?
        for list in lists where list.target != nil && list.editable.contains(where: { $0.id == show.id }) != add {
            do {
                let client = client(list.service)
                try await authorised(list.service, owner: owner) { token in
                    guard token.target == list.target else { throw CancellationError() }
                    try await client.change(show, add: add, token: token)
                }
                guard owner == self.owner, var current = self.list(list.service), current.target == list.target
                else {
                    continue
                }
                var items = current.editable.filter { $0.id != show.id }
                if add { items.insert(WatchList.entry(show), at: 0) }
                if list.service == .trakt { current.items = items } else { current.custom = items }
                replace(current, owner: owner)
            } catch is CancellationError {
                continue
            } catch {
                problem = problem ?? error.localizedDescription
            }
        }
        return problem
    }
}

// MARK: Sign-in flow

/// Gets a code, waits for the person to approve it and stores the token.
@MainActor final class WatchLink: ObservableObject {
    enum Stage: Equatable {
        case starting
        case waiting(DeviceCode)
        case done(String)
        case failed(String)
    }
    @Published private(set) var stage = Stage.starting
    private var task: Task<Void, Never>?

    func start(_ service: WatchService, with watch: Watchlists, write: Bool = false) {
        task?.cancel()
        stage = .starting
        let client = watch.client(service)
        let owner = watch.owner
        task = Task {
            do {
                var code = try await client.start(write: write)
                stage = .waiting(code)
                var wait = code.interval
                var renewals = 0
                var failures = 0
                while !Task.isCancelled {
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    // A code lasts a few minutes. Replace it quietly a couple of times before giving up.
                    if Date() >= code.expires {
                        renewals += 1
                        guard renewals <= 2 else { throw Problem("The code has expired. Try again.") }
                        code = try await client.start(write: write)
                        wait = code.interval
                        stage = .waiting(code)
                        continue
                    }
                    let answer: WatchPoll
                    do {
                        answer = try await client.poll(code)
                        failures = 0
                    } catch let error as URLError {
                        // Keep waiting through short network drops.
                        failures += 1
                        if failures >= 5 { throw error }
                        continue
                    }
                    switch answer {
                    case .pending: continue
                    case .slower: wait += 5
                    case .done(let token):
                        try Task.checkCancellation()
                        guard owner == watch.owner, watch.allowed else { throw CancellationError() }
                        let name = try await watch.connect(service, token: token, write: write)
                        stage = .done(name)
                        return
                    }
                }
            } catch {
                if !Task.isCancelled && !(error is CancellationError) {
                    stage = .failed(error.localizedDescription)
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}

enum WatchQR {
    static func image(_ text: String, scale: CGFloat = 14) -> CGImage? {
        QRImage.make(text, scale: scale)
    }
}
