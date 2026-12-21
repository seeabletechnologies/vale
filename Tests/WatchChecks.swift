import Foundation

// A stand-in for api.trakt.tv, auth.trakt.tv and api.simkl.com.
final class FakeWatchServer: WatchTransport {
    typealias Route = (URLRequest) -> (Int, Any?, [String: String])
    var routes = [String: Route]()
    var log = [URLRequest]()
    func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        log.append(r)
        let url = r.url!
        let route = routes[(r.httpMethod ?? "GET") + " " + url.host! + url.path]
        let (status, body, headers) = route?(r) ?? (404, nil, [:])
        let data = body.map { try! JSONSerialization.data(withJSONObject: $0) } ?? Data()
        return (
            data, HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        )
    }
    var calls: [String] { log.map { ($0.httpMethod ?? "GET") + " " + $0.url!.path } }
    func clear() { log = [] }
    func json(_ r: URLRequest) -> JSON {
        (try? JSONSerialization.jsonObject(with: r.httpBody ?? Data())) as? JSON ?? [:]
    }
    func form(_ r: URLRequest) -> [String: String] {
        var parts = URLComponents()
        parts.percentEncodedQuery = String(decoding: r.httpBody ?? Data(), as: UTF8.self)
        return Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }
    func query(_ r: URLRequest) -> [String: String] {
        let items = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }
}

private func traktItem(_ kind: String, _ imdb: String?, _ title: String, listed: String) -> JSON {
    var ids: JSON = ["trakt": Int.random(in: 1...99999), "slug": title.lowercased()]
    if let imdb { ids["imdb"] = imdb }
    return [
        "rank": 1, "id": 7, "listed_at": listed, "type": kind, kind: ["title": title, "year": 2020, "ids": ids],
    ]
}

private func simklItem(
    _ kind: String, _ imdb: String, _ title: String, status: String = "plantowatch", added: String = ""
)
    -> JSON
{
    [
        "status": status, "added_to_watchlist_at": added,
        kind: ["title": title, "year": 2021, "ids": ["simkl": 5, "imdb": imdb]],
    ]
}

private func simklActivity(all: String, plan: String = "a", watching: String = "a", removed: String = "a") -> JSON {
    var o: JSON = ["all": all, "settings": ["all": "s"]]
    for type in ["tv_shows", "anime", "movies"] {
        o[type] = [
            "all": all, "rated_at": "r", "playback": "p", "plantowatch": plan, "watching": watching,
            "completed": "a",
            "hold": "a", "dropped": "a", "removed_from_list": removed,
        ]
    }
    return o
}

@MainActor func checkWatchlists() async throws {
    let server = FakeWatchServer()
    let trakt = WatchClient(service: .trakt, clientID: "trakt-id", transport: server, version: "9.9")
    let simkl = WatchClient(service: .simkl, clientID: "simkl-id", transport: server, version: "9.9")

    // Sign in with a device code.
    server.routes["POST auth.trakt.tv/oauth/device/code"] = { _ in
        (
            200,
            [
                "device_code": "dev", "user_code": "ABCD1234", "verification_url": "https://auth.trakt.tv/activate",
                "expires_in": 600, "interval": 5,
            ], [:]
        )
    }
    let code = try await trakt.start()
    let first = server.log[0]
    check(
        code.user == "ABCD1234" && code.direct == code.page && code.interval == 5
            && server.json(first)["client_id"] as? String == "trakt-id"
            && first.value(forHTTPHeaderField: "trakt-api-version") == "2"
            && first.value(forHTTPHeaderField: "User-Agent") == "Vale/9.9",
        "Trakt device code request and reply")
    var replies: [(Int, Any?)] = [(400, nil), (429, nil), (418, nil)]
    server.routes["POST auth.trakt.tv/oauth/device/token"] = { _ in
        let next = replies.removeFirst()
        return (next.0, next.1, [:])
    }
    check(try await trakt.poll(code) == .pending, "Trakt 400 means keep waiting")
    check(try await trakt.poll(code) == .slower, "Trakt 429 means poll more slowly")
    var declined = false
    do { _ = try await trakt.poll(code) } catch { declined = error.localizedDescription.contains("declined") }
    check(declined, "Trakt 418 means the person said no")
    replies = [(200, ["access_token": "at1", "refresh_token": "rt1", "expires_in": 604800, "created_at": 1])]
    if case .done(let token) = try await trakt.poll(code) {
        check(token.access == "at1" && token.refresh == "rt1" && !token.stale, "Trakt token from an approved code")
    } else {
        check(false, "Trakt token from an approved code")
    }

    server.clear()
    server.routes["POST api.simkl.com/oauth2/device"] = { _ in
        (
            200,
            [
                "device_code": "sdev", "user_code": "WXYZ-1234", "verification_uri": "https://simkl.com/pin",
                "verification_uri_complete": "https://simkl.com/pin/WXYZ-1234", "expires_in": 900, "interval": 5,
            ], [:]
        )
    }
    let pin = try await simkl.start()
    let asked = server.log[0]
    check(
        pin.direct.hasSuffix("WXYZ-1234") && server.form(asked)["scope"] == "media:read"
            && server.query(asked)["client_id"] == "simkl-id" && server.query(asked)["app-name"] == "vale"
            && server.query(asked)["app-version"] == "9.9"
            && asked.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded",
        "Simkl starts with read permission only and names the app")
    _ = try await simkl.start(write: true)
    check(
        server.form(server.log.last!)["scope"] == "media:read media:write",
        "only explicit approval requests write access")
    var pending: JSON = ["error": "authorization_pending"]
    server.routes["POST api.simkl.com/oauth2/token"] = { _ in (400, pending, [:]) }
    check(try await simkl.poll(pin) == .pending, "Simkl pending")
    pending = ["error": "slow_down"]
    check(try await simkl.poll(pin) == .slower, "Simkl slow down")
    pending = ["error": "expired_token"]
    var expired = false
    do { _ = try await simkl.poll(pin) } catch { expired = error.localizedDescription.contains("expired") }
    check(expired, "Simkl expired code")
    let plus = try simkl.request("https://api.simkl.com", "/x", form: ["a": "1+1 & 2"])
    check(
        String(decoding: plus.httpBody!, as: UTF8.self) == "a=1%2B1%20%26%202",
        "form values escape plus and ampersand")

    // Trakt lists: every page of both types, newest first, titles without an IMDb ID left out.
    let token = WatchToken(access: "at1", refresh: "rt1", expires: Date().addingTimeInterval(604_800))
    var watchStamp = "2026-12-01T00:00:00.000Z"
    server.routes["GET api.trakt.tv/sync/last_activities"] = { _ in
        (
            200,
            [
                "all": "x", "movies": ["watchlisted_at": watchStamp],
                "shows": ["watchlisted_at": "2026-11-01T00:00:00.000Z"],
            ], [:]
        )
    }
    server.routes["GET api.trakt.tv/sync/watchlist/movies/added/desc"] = { r in
        let page = server.query(r)["page"]
        let rows =
            page == "1"
            ? [
                traktItem("movie", "tt0000001", "One", listed: "2026-12-03T00:00:00.000Z"),
                traktItem("movie", nil, "No IMDb", listed: "2026-12-02T00:00:00.000Z"),
            ]
            : [traktItem("movie", "tt0000002", "Two", listed: "2026-10-01T00:00:00.000Z")]
        return (200, rows, ["X-Pagination-Page-Count": "2"])
    }
    server.routes["GET api.trakt.tv/sync/watchlist/shows/added/desc"] = { _ in
        (
            200, [traktItem("show", "tt0000003", "Three", listed: "2026-11-15T00:00:00.000Z")],
            ["X-Pagination-Page-Count": "1"]
        )
    }
    server.clear()
    var list = try await trakt.update(WatchList(service: .trakt), token: token)
    check(
        list.items.map(\.id) == ["tt0000001", "tt0000003", "tt0000002"], "Trakt watchlist pages merged newest first"
    )
    check(
        list.items[1].type == "series" && list.items[0].type == "movie" && list.items[0].year == "2020"
            && list.items[0].poster.hasSuffix("/poster/medium/tt0000001/img"),
        "Trakt titles become Vale titles with artwork")
    check(
        server.log.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer at1" }
            && server.query(server.log[1])["limit"] == "100",
        "Trakt requests are signed and ask for full pages")
    server.clear()
    list = try await trakt.update(list, token: token)
    check(server.calls == ["GET /sync/last_activities"], "an unchanged Trakt watchlist costs one small request")
    watchStamp = "2026-12-05T00:00:00.000Z"
    server.clear()
    list = try await trakt.update(list, token: token)
    check(server.calls.count == 4, "a changed Trakt watchlist is fetched again")

    // Simkl: one full fetch, then only what changed.
    var activity = simklActivity(all: "T1")
    server.routes["GET api.simkl.com/sync/activities"] = { _ in (200, activity, [:]) }
    server.routes["GET api.simkl.com/sync/all-items/all/plantowatch"] = { r in
        if server.query(r)["extended"] == "ids_only" {
            return (200, ["movies": [simklItem("movie", "tt0000011", "Kept")]], [:])
        }
        return (
            200,
            [
                "movies": [
                    simklItem("movie", "tt0000011", "Kept", added: "2026-01-02"),
                    simklItem("movie", "tt0000012", "Gone later", added: "2026-01-01"),
                ],
                "anime": [
                    [
                        "status": "plantowatch", "anime_type": "movie", "added_to_watchlist_at": "2026-01-03",
                        "show": ["title": "Anime Film", "ids": ["simkl": 9, "imdb": "tt0000013"]],
                    ],
                    [
                        "status": "plantowatch", "anime_type": "tv",
                        "show": ["title": "No IMDb", "ids": ["simkl": 10]],
                    ],
                ],
            ], [:]
        )
    }
    server.clear()
    var plan = try await simkl.update(WatchList(service: .simkl), token: token)
    check(
        plan.items.map(\.id) == ["tt0000013", "tt0000011", "tt0000012"] && plan.items[0].type == "movie"
            && plan.stamps["all"] == "T1"
            && server.calls == ["GET /sync/activities", "GET /sync/all-items/all/plantowatch"],
        "Simkl first sync reads Plan to Watch once")
    server.clear()
    plan = try await simkl.update(plan, token: token)
    check(server.calls == ["GET /sync/activities"], "Simkl skips the list when activities have not moved")
    activity = simklActivity(all: "T2", plan: "b", watching: "b")
    var since = ""
    server.routes["GET api.simkl.com/sync/all-items"] = { r in
        since = server.query(r)["date_from"] ?? ""
        return (
            200,
            [
                "shows": [simklItem("show", "tt0000014", "New show")],
                "movies": [simklItem("movie", "tt0000013", "Anime Film", status: "completed")],
            ], [:]
        )
    }
    server.clear()
    plan = try await simkl.update(plan, token: token)
    check(
        since == "T1" && plan.items.map(\.id) == ["tt0000014", "tt0000011", "tt0000012"]
            && plan.stamps["all"] == "T2",
        "Simkl delta adds new plans and drops titles that moved to another status")
    activity = simklActivity(all: "T3", plan: "b", watching: "b", removed: "c")
    server.clear()
    plan = try await simkl.update(plan, token: token)
    check(
        plan.items.map(\.id) == ["tt0000011"] && server.calls.last == "GET /sync/all-items/all/plantowatch",
        "Simkl removals are found by comparing IDs")
    activity = simklActivity(all: "T4", plan: "b", watching: "b", removed: "c")
    server.clear()
    plan = try await simkl.update(plan, token: token)
    check(
        server.calls == ["GET /sync/activities"] && plan.stamps["all"] == "T4",
        "Simkl custom-list activity alone fetches nothing")

    // The open profile's lists.
    let vault = MemoryVault()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ValeWatch-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let ids: [WatchService: String] = [.trakt: "trakt-id", .simkl: ""]
    let watch = Watchlists(owner: "tv.1", vault: vault, transport: server, ids: ids, folder: folder)
    check(
        watch.available(.trakt) && !watch.available(.simkl) && watch.lists.isEmpty,
        "a service without a client ID is hidden")
    server.routes["GET api.trakt.tv/users/settings"] = { _ in
        (200, ["user": ["username": "alex", "name": "Alex"]], [:])
    }
    let name = try await watch.connect(.trakt, token: token)
    check(
        name == "alex" && watch.list(.trakt)?.items.count == 3 && watch.list(.trakt)?.user == "alex",
        "connecting Trakt fetches the watchlist")
    check(vault.read("trakt.tv.1") == token, "the token is stored for this profile only")

    var added: JSON = [:]
    server.routes["POST api.trakt.tv/sync/watchlist"] = { r in
        added = server.json(r)
        return (
            201,
            [
                "added": ["movies": 1, "shows": 0], "existing": ["movies": 0, "shows": 0],
                "not_found": ["movies": [], "shows": []],
            ], [:]
        )
    }
    let film = Show(id: "tt0000099", name: "Film", poster: "p")
    server.clear()
    _ = await watch.add(film)
    _ = await watch.remove(list.items[0])
    check(
        server.calls.isEmpty && !watch.editableContains(list.items[0]),
        "import-only Trakt cannot modify remote titles")
    try watch.setTwoWay(.trakt, enabled: true)
    let persisted = Watchlists(owner: "tv.1", vault: vault, transport: server, ids: ids, folder: folder)
    check(persisted.editableContains(list.items[0]), "a Trakt opt-in belongs to this account and profile")
    check(await watch.add(film) == nil && watch.contains(film), "adding to My List adds to the Trakt watchlist")
    check(
        ((added["movies"] as? [JSON])?.first?["ids"] as? JSON)?["imdb"] as? String == "tt0000099", "add by IMDb ID")
    server.clear()
    check(
        await watch.add(Show(id: "vale:magnet:1", name: "Clip")) == nil && server.log.isEmpty,
        "local videos stay local")
    server.routes["POST api.trakt.tv/sync/watchlist/remove"] = { _ in (200, ["deleted": ["movies": 1]], [:]) }
    check(
        await watch.remove(Show(id: "tt7777777", name: "Never listed")) == nil && server.log.isEmpty,
        "only listed titles are removed")
    check(await watch.remove(film) == nil && !watch.contains(film), "removing from My List removes from Trakt")
    server.routes["POST api.trakt.tv/sync/watchlist"] = { _ in (420, nil, [:]) }
    check(
        await watch.add(film)?.contains("full") == true && !watch.contains(film), "a full Trakt watchlist says so")

    try watch.setTwoWay(.trakt, enabled: false)
    server.clear()
    _ = await watch.add(film)
    check(server.calls.isEmpty, "turning sync off stops writes immediately")

    // A malformed success must leave both the cache and its change timestamps intact.
    let original = watch.list(.trakt)
    let movieRoute = "GET api.trakt.tv/sync/watchlist/movies/added/desc"
    let validMovies = server.routes[movieRoute]
    watchStamp = "changed"
    server.routes[movieRoute] = { _ in (200, ["bad": "data"], [:]) }
    check(
        await watch.sync(force: true) != nil && watch.list(.trakt) == original,
        "bad Trakt response preserves previous data")
    server.routes[movieRoute] = validMovies
    let outage = FakeWatchServer()
    outage.routes["GET api.trakt.tv/sync/last_activities"] = { _ in (503, [:], [:]) }
    let offline = Watchlists(owner: "new", vault: vault, transport: outage, ids: ids, folder: nil)
    do {
        try await offline.connect(.trakt, token: token)
        check(false, "initial sync failure should throw")
    } catch {
        check(
            offline.lists.isEmpty && vault.read("trakt.new") == nil,
            "no success or partial account after an initial 503")
    }

    // Renew a stale token once, and keep the new single-use refresh token.
    vault.write(WatchToken(access: "old", refresh: "rt1", expires: Date()), "trakt.tv.1")
    var refreshBody: JSON = [:]
    server.routes["POST auth.trakt.tv/oauth/token"] = { r in
        refreshBody = server.json(r)
        return (200, ["access_token": "at2", "refresh_token": "rt2", "expires_in": 604800], [:])
    }
    watchStamp = "2026-12-06T00:00:00.000Z"
    check(await watch.sync(force: true) == nil, "sync with a renewed token")
    check(
        vault.read("trakt.tv.1")?.refresh == "rt2" && refreshBody["refresh_token"] as? String == "rt1"
            && refreshBody["redirect_uri"] as? String == WatchKeys.redirect,
        "renewal replaces both Trakt tokens")
    server.clear()
    check(await watch.sync() == nil && server.log.isEmpty, "no second check within a minute")

    // A revoked sign-in disconnects with a message.
    server.routes["GET api.trakt.tv/sync/last_activities"] = { _ in (401, nil, [:]) }
    server.routes["POST auth.trakt.tv/oauth/token"] = { _ in (400, ["error": "invalid_grant"], [:]) }
    let lapsed = await watch.sync(force: true)
    check(
        lapsed?.contains("expired") == true && watch.lists.isEmpty && vault.read("trakt.tv.1") == nil,
        "lapsed sign-in disconnects")

    // Lists belong to one profile, and kids profiles have none.
    vault.write(token, "trakt.tv.2")
    let cached = WatchList(service: .trakt, user: "sam", items: [film], stamps: ["movies": "m"], checked: Date())
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try JSONEncoder().encode([cached]).write(to: Watchlists.file("tv.2", in: folder)!)
    watch.open(owner: "tv.2", allowed: true)
    check(watch.list(.trakt)?.user == "sam" && watch.contains(film), "another profile opens its own cached list")
    watch.open(owner: "tv.2", allowed: false)
    check(watch.lists.isEmpty, "kids profiles show no watchlists")
    Watchlists.forget(owner: "tv.2", vault: vault, folder: folder)
    watch.open(owner: "tv.2", allowed: true)
    check(watch.lists.isEmpty && vault.read("trakt.tv.2") == nil, "deleting a profile forgets its sign-ins")

    // Simkl's normal list is always an import. Only dedicated lists can receive writes.
    let simklWatch = Watchlists(
        owner: "phone", vault: vault, transport: server, ids: [.simkl: "simkl-id"], folder: folder)
    server.routes["GET api.simkl.com/users/settings"] = { _ in
        (200, ["user": ["name": "jo"], "account": ["id": 55]], [:])
    }
    activity = simklActivity(all: "T9")
    check(simklWatch.accountsTitle == "Simkl", "Simkl-only builds omit Trakt from account titles")
    check(watch.accountsTitle == "Trakt", "Trakt-only builds omit Simkl from account titles")
    let both = Watchlists(owner: "both", vault: vault, transport: server, ids: [.trakt: "test", .simkl: "test"], folder: nil)
    check(both.accountsTitle == "Trakt & Simkl", "account titles include both configured services")
    try await simklWatch.connect(.simkl, token: token)
    check(simklWatch.list(.simkl)?.items.count == 3, "Simkl list loads")
    let kept = Show(id: "tt0000011", name: "Kept")
    server.clear()
    _ = await simklWatch.remove(kept)
    _ = await simklWatch.add(film)
    check(server.calls.isEmpty && simklWatch.contains(kept), "Simkl import never writes to watch history")
    let initial = simklWatch.list(.simkl)
    activity = simklActivity(all: "T10", removed: "T10")
    let planRoute = "GET api.simkl.com/sync/all-items/all/plantowatch"
    let validPlan = server.routes[planRoute]
    server.routes[planRoute] = { _ in (200, ["unexpected": 1], [:]) }
    check(
        await simklWatch.sync(force: true) != nil && simklWatch.list(.simkl) == initial,
        "bad Simkl removal response cannot clear Plan to Watch")
    server.routes[planRoute] = validPlan
    var grant = token
    grant.scope = "media:read media:write"
    let index = "GET api.simkl.com/lists/user/55"
    server.routes[index] = { _ in (200, ["error": "premium_only"], [:]) }
    do {
        try await simklWatch.connect(.simkl, token: grant, write: true)
        check(false, "a premium error card must fail")
    } catch {
        check(
            simklWatch.list(.simkl) == initial && vault.read("simkl.phone")?.target == nil,
            "a failed write grant keeps read-only access")
    }
    let page = ["page": 1, "total_pages": 1]
    let movies: JSON = [
        "id": 1, "name": "Vale (Movies)", "media_type": "movies", "privacy": "private",
        "type": "regular", "role": "owner", "pagination": page, "items": [],
    ]
    let shows: JSON = [
        "id": 2, "name": "Vale (TV)", "media_type": "tv", "privacy": "private",
        "type": "regular", "role": "owner", "pagination": page, "items": [],
    ]
    server.routes[index] = { _ in (200, ["lists": [movies], "pagination": page], [:]) }
    server.routes["POST api.simkl.com/lists"] = { r in
        let body = server.json(r)
        return (body.str("privacy") == "private" && body.str("media_type") == "tv" ? 201 : 400, shows, [:])
    }
    server.routes["GET api.simkl.com/lists/1"] = { _ in (200, movies, [:]) }
    server.routes["GET api.simkl.com/lists/2"] = { _ in (200, shows, [:]) }
    server.routes["POST api.simkl.com/lists/1/items"] = { _ in (201, ["added": 1], [:]) }
    server.routes["POST api.simkl.com/lists/1/items/remove"] = { _ in (200, ["deleted": 1], [:]) }
    try await simklWatch.connect(.simkl, token: grant, write: true)
    check(
        server.calls.filter { $0 == "POST /lists" }.count == 1,
        "reuse an existing private Simkl list and create only the missing one")
    server.clear()
    check(
        await simklWatch.add(kept) == nil && simklWatch.editableContains(kept),
        "Simkl sync adds a private list item")
    check(
        await simklWatch.remove(kept) == nil && !simklWatch.editableContains(kept) && simklWatch.contains(kept)
            && server.calls == ["POST /lists/1/items", "POST /lists/1/items/remove"],
        "removing a bookmark leaves Plan to Watch and history intact")
    var remote = shows
    remote["items"] = [["ids": ["imdb": "tt0000098"], "title": "Remote"]]
    server.routes["GET api.simkl.com/lists/2"] = { _ in (200, remote, [:]) }
    activity = simklActivity(all: "T11", removed: "T10")
    activity["custom_lists"] = ["lists": ["all": "T11"]]
    check(
        await simklWatch.sync(force: true) == nil && simklWatch.rows.last?.items.first?.name == "Remote",
        "remote changes in a Simkl private list appear in Vale")
    try simklWatch.setTwoWay(.simkl, enabled: false)
    check(simklWatch.rows.count == 1 && simklWatch.contains(kept), "disabling Simkl sync keeps read-only imports")

    let blocked = DelayedRenewal()
    let slot = "trakt.tv.race"
    vault.write(WatchToken(access: "before", refresh: "old", expires: Date()), slot)
    let racing = Watchlists(owner: "tv.race", vault: vault, transport: blocked, ids: ids, folder: nil)
    let sync = Task { await racing.sync(force: true) }
    for _ in 0..<1000 {
        if await blocked.waiting() { break }
        try await Task.sleep(for: .milliseconds(1))
    }
    check(await blocked.waiting(), "refresh is in flight")
    racing.disconnect(.trakt)
    await blocked.resume()
    _ = await sync.value
    let restarted = Watchlists(owner: "tv.race", vault: vault, transport: blocked, ids: ids, folder: nil)
    check(
        vault.read(slot) == nil && restarted.lists.isEmpty,
        "delayed refresh cannot resurrect a disconnected account")
    check(WatchQR.image("https://simkl.com/pin/WXYZ-1234") != nil, "QR code for the sign-in page")
}

// Returns a valid response even after cancellation, like a response already in the network queue.
private actor DelayedRenewal: WatchTransport {
    private var pending: CheckedContinuation<Void, Never>?
    func waiting() -> Bool { pending != nil }
    func resume() {
        pending?.resume()
        pending = nil
    }
    func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = r.url!
        var body: JSON = [:]
        if url.path == "/oauth/token" {
            await withCheckedContinuation { pending = $0 }
            body = ["access_token": "new", "refresh_token": "next", "expires_in": 604800]
        }
        return (
            try JSONSerialization.data(withJSONObject: body),
            HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        )
    }
}
