import CryptoKit
import Foundation

typealias JSON = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func str(_ key: String) -> String { self[key] as? String ?? (self[key] as? NSNumber)?.stringValue ?? "" }
    func rows(_ key: String) -> [JSON] { self[key] as? [JSON] ?? [] }
    func texts(_ key: String) -> [String] { self[key] as? [String] ?? [] }
    func obj(_ key: String) -> JSON { self[key] as? JSON ?? [:] }
}
extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func or(_ other: String) -> String { clean.isEmpty ? other : self }
    var digest: String { SHA256.hash(data: Data(utf8)).map { String(format: "%02x", $0) }.joined() }
    var web: URL? {
        guard let url = URL(string: self), let h = url.host, !h.isEmpty,
            url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost"].contains(h))
        else { return nil }
        return url
    }
}
struct Problem: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
struct Episode: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var season = 0
    var number = 0
    var image = ""
    var duration = ""
    var release = ""
    var introEnd: Double?
    var recapEnd: Double?
    var introStart: Double?
    var recapStart: Double?
    var label: String { number > 0 ? "S\(season):E\(number)  \(name)" : name }
    var tileLabel: String {
        let code = season == 0 ? "Special \(number)" : "S\(season) E\(number)"
        guard number > 0 else { return name }
        return name.clean.isEmpty || name == "Episode \(number)" ? code : "\(code) · \(name)"
    }
    static func ordered(_ episodes: [Episode]) -> [Episode] {
        episodes.unique().sorted {
            ($0.season == 0 ? Int.max : $0.season, $0.number) <
                ($1.season == 0 ? Int.max : $1.season, $1.number)
        }
    }
    static func merging(_ full: [Episode], with preview: [Episode]) -> [Episode] {
        let slots = Set(full.filter { $0.number > 0 }.map { [$0.season, $0.number] })
        return ordered(full + preview.filter { !slots.contains([$0.season, $0.number]) })
    }
    var available: Bool {
        release.count < 10 || String(release.prefix(10)) <= String(Date().ISO8601Format().prefix(10))
    }
}
struct Show: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var type = "movie"
    var poster = ""
    var background = ""
    var logo = ""
    var year = ""
    var summary = ""
    var genres: [String] = []
    var credits: [String] = []
    var runtime = ""
    var episodes: [Episode] = []
    var trailer = ""
    var link = ""
    var popularity: Double?
    var rating: Double?
    var series: Bool { type == "series" || type == "anime" }
    var sample: Bool { id == "vale:blacktide" }
    // Some add-ons return the same poster at different sizes or with different access tokens.
    private func sameArtwork(_ first: String, _ second: String) -> Bool {
        if first == second { return true }
        guard let a = first.web, let b = second.web else { return false }
        return a.host == b.host && a.path == b.path
    }
    var backdrop: String? {
        if sample { return background }
        guard let url = background.web, !url.pathComponents.contains("poster") else { return nil }
        if !id.hasPrefix("vale:") && sameArtwork(background, poster) { return nil }
        return background
    }
    var titleLogo: String? {
        guard logo.web != nil, !sameArtwork(logo, poster), !sameArtwork(logo, background) else { return nil }
        return logo
    }
    var first: Episode {
        episodes.first(where: \.available) ?? episodes.first
            ?? Episode(id: id, name: name, image: background, duration: runtime)
    }
    static let tide = Show(
        id: "vale:blacktide", name: "Black Tide", type: "series", poster: "art0", background: "art1", year: "2026",
        summary: "A detective returns to her island home when a fishing boat washes ashore without its crew.",
        genres: ["Mystery", "Thriller", "Limited Series"],
        episodes: ["The Return", "Low Water", "Undertow"].enumerated().map {
            Episode(
                id: "vale:preview:\($0.offset)", name: $0.element, season: 1, number: $0.offset + 1,
                image: ["art2", "art3", "art0"][$0.offset], duration: "Preview")
        })
    static let bunny = Show(
        id: "vale:bunny", name: "Big Buck Bunny",
        poster: "https://images.metahub.space/background/medium/tt1254207/img",
        background: "https://images.metahub.space/background/medium/tt1254207/img", year: "2008",
        summary:
            "A gentle giant takes on three mischievous forest animals. An open film from the Blender Foundation.",
        genres: ["Animation", "Comedy"], runtime: "10m",
        link: "https://download.blender.org/peach/bigbuckbunny_movies/BigBuckBunny_320x180.mp4")
    static let sintel = Show(
        id: "vale:sintel", name: "Sintel Trailer",
        poster: "https://images.metahub.space/background/medium/tt1727587/img",
        background: "https://images.metahub.space/background/medium/tt1727587/img", year: "2010",
        summary: "A young traveller searches for her lost dragon. An open film from the Blender Foundation.",
        genres: ["Fantasy", "Adventure"], runtime: "Trailer",
        link: "https://download.blender.org/durian/trailer/sintel_trailer-480p.mp4")
    static let samples = [bunny, sintel]
    static func parse(_ j: JSON) -> Show? {
        guard !j.str("id").isEmpty, !j.str("name").isEmpty else { return nil }
        var show = Show(
            id: j.str("id"), name: j.str("name"), type: j.str("type").or("movie"), poster: j.str("poster"),
            background: j.str("background"), logo: j.str("logo"), year: j.str("releaseInfo").or(j.str("year")),
            summary: j.str("description"), genres: j.texts("genres"),
            credits: j.texts("director") + j.texts("cast"), runtime: j.str("runtime"))
        show.popularity = Double(j.str("popularity").or(j.obj("popularities").str("stremio")))
        show.rating = Double(j.str("imdbRating"))
        if show.genres.isEmpty { show.genres = j.texts("genre") }
        let yt = j.rows("trailers").first?.str("source") ?? j.rows("trailerStreams").first?.str("ytId") ?? ""
        if yt.range(of: "^[a-zA-Z0-9_-]{11}$", options: .regularExpression) != nil {
            show.trailer = "https://www.youtube.com/watch?v=" + yt
        }
        if let url = j.rows("trailerStreams").first?.str("url").web { show.trailer = url.absoluteString }
        if show.series {
            show.episodes = j.rows("videos").compactMap { v -> Episode? in
                guard !v.str("id").isEmpty else { return nil }
                let num = Int(v.str("episode").or(v.str("number"))) ?? 0
                return Episode(
                    id: v.str("id"), name: v.str("title").or(v.str("name")).or("Episode \(num)"),
                    season: Int(v.str("season")) ?? 1, number: num, image: v.str("thumbnail"),
                    duration: v.str("runtime"), release: v.str("released"), introEnd: Double(v.str("introEnd")),
                    recapEnd: Double(v.str("recapEnd")), introStart: Double(v.str("introStart")),
                    recapStart: Double(v.str("recapStart")))
            }
            show.episodes = Episode.ordered(show.episodes)
        }
        return show
    }
}
struct Entry: Identifiable, Codable, Hashable {
    var show: Show
    var ep: Episode
    var id: String { ep.id }
    var next: Entry? {
        guard let i = show.episodes.firstIndex(where: { $0.id == id }), i + 1 < show.episodes.count,
            show.episodes[i + 1].available, ep.season == 0 || show.episodes[i + 1].season != 0
        else { return nil }
        return Entry(show: show, ep: show.episodes[i + 1])
    }
}
struct History: Codable, Identifiable {
    var entry: Entry
    var elapsed: Double
    var length: Double
    var date = Date()
    var id: String { entry.id }
    var fraction: Double { length > 0 ? min(1, elapsed / length) : 0 }
    var tileDetail: String {
        if entry.show.series { return entry.ep.tileLabel }
        let remaining = length - elapsed
        guard remaining.isFinite && remaining > 0 && remaining < 1e8 else { return entry.show.year }
        return "\(Int(ceil(remaining / 60))) min left"
    }
}
struct Track: Codable, Identifiable, Hashable {
    let url: String
    let lang: String
    let name: String
    let forced: Bool
    var id: String { url }
    static func parse(_ j: JSON) -> Track? {
        guard j.str("url").web != nil else { return nil }
        let name = j.str("name").or(j.str("title")).or(j.str("lang"))
        return Track(
            url: j.str("url"), lang: j.str("lang"), name: name,
            forced: j["forced"] as? Bool == true
                || SubtitlePolicy.forced(
                    name + " " + j.str("id") + " " + j.str("lang") + " "
                        + (j.str("url").web?.lastPathComponent ?? ""))
        )
    }
}
struct Stream: Codable, Hashable, Identifiable {
    var url: String
    var provider: String
    var note = ""
    var index: Int?
    var subs: [Track] = []
    var headers: [String: String] = [:]
    var id: String { url + "#\(index ?? -1)" }
    var torrent: Bool { url.lowercased().hasPrefix("magnet:") }
    var quality: Int {
        let s = (note + " " + provider + " " + url.prefix(150)).lowercased()
        return s.contains("2160") || s.contains("4k")
            ? 2160 : [1440, 1080, 720, 540, 480, 360].first { s.contains("\($0)p") } ?? 0
    }
    var label: String {
        quality == 2160
            ? "4K" + (note.lowercased().contains("hdr") ? " HDR" : "") : quality > 0 ? "\(quality)p" : provider
    }
    var kind: String { torrent ? "Torrent" : url.hasPrefix("file:") ? "On device" : "Direct" }
    static func parse(_ j: JSON, provider: String) -> Stream? {
        var src = j.str("url")
        let hash = j.str("infoHash")
        if hash.range(of: "^[A-Fa-f0-9]{40}$", options: .regularExpression) != nil {
            var parts = URLComponents(string: "magnet:?xt=urn:btih:" + hash)!
            for s in j.texts("sources") where s.hasPrefix("tracker:") {
                parts.queryItems?.append(URLQueryItem(name: "tr", value: String(s.dropFirst(8))))
            }
            src = parts.string ?? ""
        }
        guard src.web != nil || src.hasPrefix("magnet:?") else { return nil }
        let hints = j.obj("behaviorHints")
        let headers = (hints.obj("proxyHeaders")["request"] as? [String: String] ?? [:]).filter {
            ["user-agent", "referer", "origin", "authorization", "cookie"].contains($0.key.lowercased())
        }
        let note = [j.str("name"), j.str("description").or(j.str("title")), hints.str("filename")].filter {
            !$0.isEmpty
        }.joined(separator: " • ")
        return Stream(
            url: src, provider: provider, note: note, index: j["fileIdx"] as? Int,
            subs: j.rows("subtitles").compactMap(Track.parse), headers: headers)
    }
    func rank(limit: Int, prefer: String) -> Int {
        let over = limit > 0 && quality > limit
        let wanted = prefer == "Torrent" && torrent || prefer == "Direct" && !torrent
        return (wanted ? 10000 : 0) + (over ? -quality : quality) + (torrent ? 0 : 10)
    }
}
enum SubtitlePolicy {
    static let modes = ["Off", "Forced Only", "Automatic", "Always On"]
    static func forced(_ s: String) -> Bool {
        let text = s.lowercased().replacingOccurrences(of: "_", with: " ")
        return text.range(of: #"\bforced\b|\bsigns?\s*(?:and|&|\+|/)\s*songs?\b"#, options: .regularExpression)
            != nil && !text.contains("not forced")
    }
    static func matches(_ code: String, _ target: String) -> Bool {
        let tag = code.lowercased().split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
        if tag.isEmpty { return false }
        let aliases = [
            "en": ["eng", "english"], "es": ["spa", "spanish"], "fr": ["fra", "fre", "french"],
            "de": ["ger", "deu", "german"], "it": ["ita", "italian"], "pt": ["por", "portuguese"],
            "ja": ["jpn", "japanese"], "ko": ["kor", "korean"], "zh": ["chi", "zho", "chinese"],
            "hi": ["hin", "hindi"],
        ]
        if tag == target || aliases[target]?.contains(tag) == true { return true }
        return code.lowercased().split(whereSeparator: { !$0.isLetter }).contains { token in
            token == target || aliases[target]?.contains(String(token)) == true
        }
    }
    static func choose(mode: String, language: String, audio: String, tracks: [(String, Bool)]) -> Int? {
        guard mode != "Off" else { return nil }
        let full = mode == "Always On" || (mode == "Automatic" && !audio.isEmpty && !matches(audio, language))
        let matching = tracks.indices.filter { matches(tracks[$0].0, language) }
        return matching.first { tracks[$0].1 != full } ?? matching.first { tracks[$0].1 }
    }
}
struct Cue: Codable {
    var start, end: Double
    var text: String
    static func parse(_ data: Data) -> [Cue] {
        func time(_ s: String) -> Double? {
            let parts = s.clean.replacingOccurrences(of: ",", with: ".").split(separator: ":").compactMap {
                Double($0)
            }
            guard (2...3).contains(parts.count) else { return nil }
            return parts.reduce(0) { $0 * 60 + $1 }
        }
        let lines = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r", with: "").components(
            separatedBy: "\n")
        var cues = [Cue]()
        for i in lines.indices where lines[i].contains("-->") {
            let times = lines[i].components(separatedBy: "-->")
            guard times.count == 2, let a = time(times[0]),
                let b = time(String(times[1].clean.prefix(while: { !$0.isWhitespace }))), a.isFinite, b.isFinite,
                b > a
            else { continue }
            let text = lines.dropFirst(i + 1).prefix(while: { !$0.clean.isEmpty }).prefix(12).joined(
                separator: "\n"
            ).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            cues.append(Cue(start: a, end: b, text: text))
        }
        return cues
    }
}
