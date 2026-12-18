import Foundation

enum TVTorrentMode: String, Codable {
    case ask, local, remote, off
    var title: String {
        switch self {
        case .ask: "Ask before playing"
        case .local: "This Apple TV"
        case .remote: "TorrServer"
        case .off: "Off"
        }
    }
}

struct TVProfile: Codable {
    var torrentMode: TVTorrentMode?
    // Set from the member when a profile opens. Optional so that older saved profiles still load.
    var kids: Bool?
    var route: TVTorrentMode {
        let choice = torrentMode ?? (server.isEmpty ? .ask : .remote)
        // A child should not be the one to agree to a peer-to-peer connection.
        return kids == true && choice == .ask ? .off : choice
    }
    var torrentHelp: String {
        kids == true
            ? "This source is a torrent. Choose how torrents play from another profile’s settings first."
            : "Enable torrent playback in Settings → Torrents."
    }
    func bestSource(_ sources: [Stream]) throws -> Stream {
        let direct = sources.filter { !$0.torrent }
        let options = route == .off || (route == .ask && !direct.isEmpty) ? direct : sources
        var limit = quality
        #if targetEnvironment(simulator)
            // The simulator decodes HEVC in software and falls behind at 4K. Sources can still select it.
            if limit == 0 { limit = 1080 }
        #endif
        guard
            let best = options.max(by: {
                $0.rank(limit: limit, prefer: "Automatic") < $1.rank(limit: limit, prefer: "Automatic")
            })
        else {
            if !sources.isEmpty { throw Problem(torrentHelp) }
            throw Problem(
                "No sources found. Add a stream provider under Settings → General → Add-ons, or choose another episode."
            )
        }
        return best
    }
    var addons = Addon.defaults
    var saved: [Show] = []
    var history: [History] = []
    var recent: [String] = []
    var hidden: [String] = []
    var mode = "Forced Only"
    var language = "en"
    var audio = "en"
    var captions = true
    var autoplay = true
    var options = EpisodeOptions()
    var buffer = 15
    var quality = 0
    var server = ""
    var sync = false

    // tvOS evicts caches. Keep only small, compressed bookmarks in defaults.
    static func bookmark(_ title: Show) -> Show {
        var copy = title
        if !title.sample { copy.episodes = [] }
        copy.credits = Array(copy.credits.prefix(5))
        copy.summary = String(copy.summary.prefix(400))
        return copy
    }
    mutating func record(_ entry: Entry, at seconds: Double, total: Double) {
        guard total > 0, seconds.isFinite, total.isFinite, seconds >= 0 else { return }
        let copy = Entry(show: Self.bookmark(entry.show), ep: entry.ep)
        history.removeAll { $0.id == entry.id }
        history.insert(History(entry: copy, elapsed: min(total, seconds), length: total), at: 0)
        history = Array(history.prefix(80))
    }
    var watching: [History] {
        var seen = Set<String>()
        return history.filter { seen.insert($0.entry.show.id).inserted && $0.elapsed > 1 && $0.fraction < 0.96 }
    }
    func position(_ id: String) -> Double {
        guard let h = history.first(where: { $0.id == id }), h.fraction < 0.96 else { return 0 }
        return h.elapsed
    }
    func preferred(_ show: Show) -> Entry {
        if let last = history.first(where: { $0.entry.show.id == show.id }) {
            let episode = show.episodes.first { $0.id == last.id } ?? last.entry.ep
            let item = Entry(show: show, ep: episode)
            if last.fraction >= 0.96, let next = item.next { return next }
            return item
        }
        return Entry(show: show, ep: show.first)
    }
    func packed() throws -> Data {
        let data = try JSONEncoder().encode(self)
        return try (data as NSData).compressed(using: .lzfse) as Data
    }
    static func unpack(_ data: Data) throws -> TVProfile {
        try JSONDecoder().decode(Self.self, from: (data as NSData).decompressed(using: .lzfse) as Data)
    }
}

struct TVRequest: Identifiable {
    let id = UUID()
    let entry: Entry
    var source: Stream?
    var trailer = false
}

enum TVServer {
    static func endpoint(_ address: String) throws -> URL {
        guard let parts = URLComponents(string: address.clean),
            let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
            parts.query == nil, parts.fragment == nil, parts.path == "" || parts.path == "/",
            let url = parts.url
        else { throw Problem("Enter the server address, for example http://media.local:8090.") }
        let ip = host.split(separator: ".").compactMap { UInt8($0) }
        let lan =
            ip.count == 4
            && (ip[0] == 10 || (ip[0] == 192 && ip[1] == 168) || (ip[0] == 172 && (16...31).contains(ip[1])))
        guard parts.scheme == "https" || (parts.scheme == "http" && (lan || host.lowercased().hasSuffix(".local")))
        else {
            throw Problem("Use HTTPS or a private LAN address for your TorrServer.")
        }
        return url
    }

    static func playlist(_ stream: Stream, server: String) throws -> URL {
        guard stream.torrent,
            URLComponents(string: stream.url)?.queryItems?.contains(where: {
                $0.name == "xt" && $0.value?.lowercased().hasPrefix("urn:btih:") == true
            }) == true
        else { throw Problem("This magnet has no BitTorrent hash.") }
        let base = try endpoint(server)
        var url = URLComponents(url: base.appendingPathComponent("stream"), resolvingAgainstBaseURL: false)!
        url.queryItems = [.init(name: "link", value: stream.url), .init(name: "m3u", value: nil)]
        guard let result = url.url else { throw Problem("Invalid magnet.") }
        return result
    }

    static func select(_ data: Data, base: URL, index: Int?) throws -> URL {
        // Keep the configured server origin even when the playlist announces an internal hostname.
        let urls: [URL] = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap {
            let line = String($0).clean
            guard !line.hasPrefix("#"), let link = URLComponents(string: line),
                link.path == "/stream" || link.path.hasPrefix("/stream/"),
                !link.path.split(separator: "/").contains(".."),
                var parts = URLComponents(url: base, resolvingAgainstBaseURL: false)
            else { return nil }
            parts.percentEncodedPath = link.percentEncodedPath
            parts.percentEncodedQuery = link.percentEncodedQuery
            return parts.url
        }
        if let i = index, i >= 0, i < Int.max {
            if let match = urls.first(where: { url in
                URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains {
                    $0.name == "index" && $0.value == String(i + 1)
                } == true
            }) {
                return match
            }
            if urls.count > 1 { throw Problem("The episode file was not found. Try another source.") }
        }
        guard
            let first = urls.first(where: {
                ["mp4", "mkv", "mov", "m4v", "avi", "webm"].contains($0.pathExtension.lowercased())
            }) ?? urls.first
        else { throw Problem("No media in the server playlist. Check the source or try again.") }
        return first
    }
    static func resolve(_ stream: Stream, server: String) async throws -> URL {
        if !stream.torrent {
            if let url = stream.url.web { return url }
            if let bundled = Bundle.main.url(forResource: "Preview", withExtension: "mov"),
                stream.url == bundled.absoluteString
            {
                return bundled
            }
            throw Problem("This source does not have a playable address.")
        }
        guard !server.isEmpty else {
            throw Problem("Enter your server address in Settings → Torrents or choose This Apple TV.")
        }
        let request = URLRequest(
            url: try playlist(stream, server: server), cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 65)
        let (data, reply) = try await URLSession.shared.data(for: request)
        guard (reply as? HTTPURLResponse)?.statusCode == 200, data.count <= 4_000_000 else {
            throw Problem("TorrServer did not return a playlist.")
        }
        return try select(data, base: endpoint(server), index: stream.index)
    }
}

extension TVServer {
    static func magnetEntry(_ input: String) throws -> Entry {
        let link = input.clean
        guard link.utf8.count <= 65536, link.lowercased().hasPrefix("magnet:?"),
            let params = URLComponents(string: link)?.queryItems,
            let hash = params.first(where: {
                $0.name == "xt" && $0.value?.lowercased().hasPrefix("urn:btih:") == true
            })?.value,
            hash.range(
                of: "^urn:btih:([a-f0-9]{40}|[a-z2-7]{32})$", options: [.caseInsensitive, .regularExpression])
                != nil
        else { throw Problem("Paste a magnet link with a valid BitTorrent v1 info hash.") }
        let display = params.first { $0.name == "dn" }?.value?.clean ?? ""
        let show = Show(
            id: "vale:magnet:" + hash.digest, name: String(display.prefix(140)).or("Magnet video"), link: link)
        return Entry(show: show, ep: show.first)
    }
}
