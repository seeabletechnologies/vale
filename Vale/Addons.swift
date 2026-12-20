import Foundation

struct Catalog: Codable, Hashable, Identifiable {
    let type, key, name: String
    var search = false
    var id: String { type + "/" + key }
}
struct Addon: Codable, Hashable, Identifiable {
    var manifest: String
    var name: String
    var resources: [String]
    var catalogs: [Catalog] = []
    var enabled = true
    // Imported manifests may embed credentials. Only explicitly shared sources go into the TV roster.
    var profileOnly: Bool?
    var id: String { manifest.digest }
    static let defaults = [
        Addon(
            manifest: "https://v3-cinemeta.strem.io/manifest.json", name: "Cinemeta",
            resources: ["catalog", "meta"],
            catalogs: [
                Catalog(type: "movie", key: "top", name: "Trending Now", search: true),
                Catalog(type: "series", key: "top", name: "Popular Series", search: true),
                Catalog(type: "movie", key: "year", name: "New Films"),
                Catalog(type: "series", key: "year", name: "New Series"),
            ]),
        Addon(
            manifest: "https://opensubtitles-v3.strem.io/manifest.json", name: "OpenSubtitles",
            resources: ["subtitles"]),
    ]
    static func decode(_ data: JSON, url: String) throws -> Addon {
        guard !data.str("id").isEmpty, !data.str("name").isEmpty else {
            throw Problem("This isn't a Stremio manifest.")
        }
        let resources = (data["resources"] as? [Any] ?? []).compactMap {
            ($0 as? String) ?? ($0 as? JSON)?["name"] as? String
        }
        let catalogs = data.rows("catalogs").compactMap { j -> Catalog? in
            guard !j.str("type").isEmpty, !j.str("id").isEmpty else { return nil }
            return Catalog(
                type: j.str("type"), key: j.str("id"), name: j.str("name").or(j.str("id")),
                search: j.rows("extra").contains { $0.str("name") == "search" }
                    || j.texts("extraSupported").contains("search"))
        }
        return Addon(manifest: url, name: data.str("name"), resources: resources, catalogs: catalogs)
    }
    static func install(_ raw: String) async throws -> Addon {
        let value = raw.clean.replacingOccurrences(of: "stremio://", with: "https://")
        guard let url = value.web, url.lastPathComponent == "manifest.json" else {
            throw Problem("Enter an HTTPS Stremio link ending in manifest.json.")
        }
        return try await decode(API.fetch(url), url: value)
    }
    func endpoint(_ resource: String, _ type: String, _ item: String, search: String = "", genre: String = "") throws -> URL {
        guard let base = manifest.web, var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw Problem("Invalid manifest.")
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.:"))
        var pieces = [resource, type, item].map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        guard !pieces.contains(where: { $0 == "." || $0 == ".." || $0.isEmpty }) else {
            throw Problem("Invalid resource.")
        }
        if !search.isEmpty {
            pieces.append("search=" + (search.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""))
        } else if !genre.isEmpty {
            pieces.append("genre=" + (genre.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""))
        }
        parts.percentEncodedPath =
            String(parts.percentEncodedPath.dropLast("manifest.json".count)) + pieces.joined(separator: "/")
            + ".json"
        guard let url = parts.url else { throw Problem("Invalid URL.") }
        return url
    }
}
struct Shelf: Identifiable, Codable {
    var id: String
    var name: String
    var shows: [Show]
}
enum API {
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 25
        return URLSession(configuration: cfg)
    }()
    static func fetch(_ url: URL) async throws -> JSON {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
            data.count < 16_000_000, let result = try JSONSerialization.jsonObject(with: data) as? JSON
        else { throw Problem("This add-on did not return a valid response.") }
        return result
    }
    static func shelves(_ addons: [Addon], query: String = "", hidden: [String] = []) async -> [Shelf] {
        await withTaskGroup(of: (Int, Shelf?).self) { group in
            var idx = 0
            for a in addons where a.enabled {
                for c in a.catalogs where (query.isEmpty || c.search) && !hidden.contains(a.id + c.id) && idx < 40 {
                    let order = idx
                    idx += 1
                    group.addTask {
                        guard let data = try? await fetch(a.endpoint("catalog", c.type, c.key, search: query))
                        else { return (order, nil) }
                        let shows = data.rows("metas").prefix(80).compactMap(Show.parse).unique()
                        return (order, shows.isEmpty ? nil : Shelf(id: a.id + c.id, name: c.name, shows: shows))
                    }
                }
            }
            var result = [(Int, Shelf)]()
            for await (i, s) in group { if let s { result.append((i, s)) } }
            return result.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
    static func details(_ s: Show, _ addons: [Addon]) async -> Show {
        // Catalogue previews can contain only the latest 20 episodes.
        if s.id.hasPrefix("vale:") { return s }
        for a in addons where a.enabled && a.resources.contains("meta") {
            if let data = try? await fetch(a.endpoint("meta", s.type, s.id)),
                var show = Show.parse(data.obj("meta")), show.id == s.id
            {
                show.poster = show.poster.or(s.poster)
                show.background = show.background.or(s.background)
                show.logo = show.logo.or(s.logo)
                if show.genres.isEmpty { show.genres = s.genres }
                if show.credits.isEmpty { show.credits = s.credits }
                show.summary = show.summary.or(s.summary)
                show.year = show.year.or(s.year)
                show.popularity = show.popularity ?? s.popularity
                show.rating = show.rating ?? s.rating
                if !s.series { return show }
                if show.series && !show.episodes.isEmpty {
                    show.episodes = Episode.merging(show.episodes, with: s.episodes)
                    return show
                }
            }
        }
        return s
    }
    static func resources<T>(_ list: [Addon], resource: String, entry: Entry, map: @escaping (JSON, String) -> T?)
        async -> [T]
    {
        await withTaskGroup(of: (Int, [T]).self) { group in
            for (index, a) in list.enumerated() where a.enabled && a.resources.contains(resource) {
                group.addTask {
                    guard let data = try? await fetch(a.endpoint(resource, entry.show.type, entry.id)) else {
                        return (index, [])
                    }
                    let rows = data.rows(resource == "stream" ? "streams" : "subtitles")
                    return (index, rows.prefix(150).compactMap { map($0, a.name) })
                }
            }
            var groups = [(Int, [T])]()
            for await value in group { groups.append(value) }
            return groups.sorted { $0.0 < $1.0 }.flatMap { $0.1 }
        }
    }
    static func sources(_ e: Entry, _ list: [Addon]) async -> [Stream] {
        if e.show.sample, let url = Bundle.main.url(forResource: "Preview", withExtension: "mov") {
            return [Stream(url: url.absoluteString, provider: "Black Tide", note: "Local artwork preview")]
        }
        if !e.show.link.isEmpty { return [Stream(url: e.show.link, provider: e.show.name)] }
        return await resources(list, resource: "stream", entry: e, map: Stream.parse).unique()
    }
    static func captions(_ e: Entry, _ list: [Addon]) async -> [Track] {
        guard !e.show.id.hasPrefix("vale:") else { return [] }
        return await resources(list, resource: "subtitles", entry: e) { j, _ in Track.parse(j) }.unique()
    }
}
extension Array where Element: Identifiable {
    func unique() -> [Element] {
        var seen = Set<Element.ID>()
        return filter { seen.insert($0.id).inserted }
    }
}

extension API {
    // Use only the user's enabled Cinemeta catalogue for its genre and ranking metadata.
    // Other add-ons contribute their own catalogue entries and search results as usual.
    private static func cinemeta(_ addons: [Addon]) -> Addon? {
        addons.first { $0.enabled && $0.manifest == Addon.defaults[0].manifest }
    }

    static func searchDetails(_ matches: [Show], shelves: [Shelf], addons: [Addon]) async -> [Show] {
        guard matches.count > 1, let provider = cinemeta(addons), provider.resources.contains("meta") else { return [] }
        let sources = shelves.filter { $0.id.hasPrefix(provider.id) }
        let ids = Set(sources.flatMap { $0.shows.map(\.id) })
        let leading = Set(sources.flatMap { $0.shows.prefix(2).map(\.id) })
        let eligible = matches.prefix(10).filter { $0.popularity == nil && ids.contains($0.id) }
        let priority = eligible.filter { leading.contains($0.id) } + eligible.filter { !leading.contains($0.id) }
        return await withTaskGroup(of: Show?.self) { group in
            for item in priority.prefix(4) {
                group.addTask {
                    guard let json = try? await fetch(provider.endpoint("meta", item.type, item.id)),
                          let detailed = Show.parse(json.obj("meta")), detailed.id == item.id else { return nil }
                    // Keep the matching title, artwork and language from the original search result.
                    var copy = item
                    copy.popularity = detailed.popularity
                    copy.rating = detailed.rating
                    return copy
                }
            }
            var result: [Show] = []
            for await item in group { if let item { result.append(item) } }
            return result
        }
    }

    static func genreMatches(_ show: Show, addons: [Addon], hidden: [String]) async -> [Show] {
        guard let provider = cinemeta(addons),
              let catalog = provider.catalogs.first(where: { $0.type == show.type && $0.key == "top" }),
              !hidden.contains(provider.id + catalog.id) else { return [] }
        return await withTaskGroup(of: [Show].self) { group in
            for genre in Discovery.genres(show).prefix(2) {
                group.addTask {
                    guard let data = try? await fetch(provider.endpoint("catalog", catalog.type, catalog.key, genre: genre))
                    else { return [] }
                    return data.rows("metas").prefix(60).compactMap(Show.parse)
                }
            }
            var titles = [Show]()
            for await batch in group { titles += batch }
            return titles.unique()
        }
    }
}
