import Foundation

var count = 0
func check(_ result: Bool, _ label: String) {
    guard result else { fatalError(label) }
    count += 1
    print("PASS", label)
}

let tracks = [("en", false), ("fra", true), ("en-GB", true)]
var feature = Show(id: "movie", name: "Movie", poster: "https://example.com/poster/1")
check(feature.backdrop == nil, "poster-only artwork is not a title-free backdrop")
feature.background = feature.poster + "?size=large"
check(feature.backdrop == nil, "resized poster is still a poster")
feature.background = "https://example.com/background/1"
feature.logo = feature.poster
check(feature.backdrop == feature.background && feature.titleLogo == nil, "reject a poster used as a logo")
feature.logo = "https://example.com/logo/1"
check(feature.titleLogo == feature.logo, "use a separate title logo")
check(Show.tide.backdrop == "art1", "preserve the bundled backdrop")
check(Show.samples.contains(.bunny) && !Show.samples.contains(where: \.sample), "exclude the artwork demo from public samples")
func selected(_ mode: String = "Forced Only", _ spoken: String = "eng", _ list: [(String, Bool)] = tracks) -> Int? {
    SubtitlePolicy.choose(mode: mode, language: "en", audio: spoken, tracks: list)
}
check(selected() == 2, "pick English forced over full")
check(selected("Off") == nil, "off means off")
check(selected("Forced Only", "de", [("en", false), ("fr", true)]) == nil, "don't substitute full captions")
check(selected("Automatic", "fr") == 0, "translate foreign audio")
check(selected("Automatic", "en-AU") == 2, "same language uses forced only")
check(selected("Always On") == 0, "full subtitles when requested")
check(SubtitlePolicy.forced("English (Forced)"), "forced display names")
check(SubtitlePolicy.forced("EN_Signs & Songs"), "signs and songs")
check(!SubtitlePolicy.forced("Unforced") && !SubtitlePolicy.forced("not forced"), "negative labels")
check(!SubtitlePolicy.forced("English SDH"), "ordinary SDH not forced")
let cues = Cue.parse(
    Data("WEBVTT\n\n1\n00:00:01.500 --> 00:00:04.000\n<b>Hi</b>\nthere\n\n00:00:05,000 --> 00:00:06,250\nBye".utf8))
check(
    cues.count == 2 && cues.first?.text == "Hi\nthere" && cues.first?.start == 1.5 && cues.last?.end == 6.25,
    "SRT and WebVTT timing")
let a = try Addon.decode(
    [
        "id": "demo", "name": "Example", "resources": ["stream", ["name": "meta"]],
        "catalogs": [["type": "movie", "id": "list", "extra": [["name": "search"]]]],
    ], url: "https://example.com/path/manifest.json")
check(a.resources == ["stream", "meta"] && a.catalogs.first?.search == true, "manifest object resources")
let url = try a.endpoint("catalog", "movie", "list", search: "Ada & Tom/1?")
check(
    url.absoluteString == "https://example.com/path/catalog/movie/list/search=Ada%20%26%20Tom%2F1%3F.json",
    "escaped Stremio search path")
let ep = try a.endpoint("stream", "series", "tt001:1:2")
check(ep.lastPathComponent == "tt001:1:2.json", "episode lookup")
let video = Show.parse([
    "id": "s", "name": "S", "type": "series",
    "videos": [["id": "s2", "season": 2, "episode": 1], ["id": "s1", "season": 1, "episode": 1]],
])!
check(
    video.first.id == "s1" && Entry(show: video, ep: video.first).next?.id == "s2", "season order and next episode")
let torrent = Stream.parse(
    [
        "sources": ["tracker:udp://tracker.example:1234/announce"], "fileIdx": 2,
        "infoHash": String(repeating: "a", count: 40), "title": "4K HDR",
    ], provider: "test")!
check(torrent.torrent && torrent.url.contains("tr=") && torrent.index == 2, "magnet and tracker mapping")
let direct = Stream.parse(["url": "https://example.com/file.mp4", "name": "1080p"], provider: "Test")!
check(
    direct.rank(limit: 1080, prefer: "Automatic") > torrent.rank(limit: 1080, prefer: "Automatic"),
    "mobile resolution preference")
check(
    torrent.rank(limit: 0, prefer: "Automatic") > direct.rank(limit: 0, prefer: "Automatic"),
    "highest quality preference")
check(
    Stream.parse(["url": "file:///etc/passwd"], provider: "Test") == nil,
    "reject remote declarations of local files")
check(Stream.parse(["url": "javascript:example"], provider: "Test") == nil, "reject script schemes")
check([direct, direct, torrent].unique().count == 2, "deduplicate streams")
let mkv = Data([
    0x1a, 0x45, 0xdf, 0xa3, 0x80, 0x18, 0x53, 0x80, 0x67, 0xff,
    0x16, 0x54, 0xae, 0x6b, 0x90, 0xae, 0x8e, 0x83, 0x81, 0x11, 0x55, 0xaa, 0x81, 0x01, 0x22, 0xb5, 0x9c, 0x83,
    0x65, 0x6e, 0x67,
])
check(Matroska.subtitles(mkv).first?.forced == true, "Matroska forced flag, no track label")
check(Matroska.subtitles(mkv).first?.language == "eng", "Matroska language tag")
check(Matroska.subtitles(mkv.prefix(15)).isEmpty, "truncated container")

let hd = CGSize(width: 1920, height: 1080)
let landscape = CGSize(width: 874, height: 402)
let portrait = CGSize(width: 402, height: 874)
var zoom = VideoZoom()
func scale(_ video: CGSize = hd, in viewport: CGSize = landscape, pinch: CGFloat = 1) -> CGFloat {
    zoom.scale(video: video, viewport: viewport, pinch: pinch)
}
check(scale() == 1 && scale(pinch: 0.5) == 1, "start fitted and prevent zooming below fit")
check(scale(pinch: 1.12) == 1.12 && scale() == 1, "follow fingers and recover after a cancelled pinch")
zoom.finishPinch(1.03)
check(!zoom.fillsScreen, "ignore accidental outward movement")
zoom.finishPinch(1.14)
check(zoom.fillsScreen && abs(scale() * 402 * 16 / 9 - 874) < 0.001, "fill a wide display without stretching")
check(scale(pinch: 3) == scale(), "stop at the edges of the screen")
check(abs(scale(in: portrait) * 402 * 9 / 16 - 874) < 0.001, "recalculate fill after rotating to portrait")
let noSize = CGSize(width: 0, height: 0)
check(scale(in: hd) == 1 && scale(noSize) == 1 && scale(in: noSize) == 1, "handle matched or unavailable dimensions")
check(abs(scale(CGSize(width: 2400, height: 1000), in: hd) - 1.35) < 0.001, "fill letterboxed cinema video")
zoom.finishPinch(0.99)
check(zoom.fillsScreen && scale(pinch: 0.9) < scale(), "follow an inward pinch while ignoring release jitter")
zoom.finishPinch(0.85)
check(!zoom.fillsScreen && scale() == 1, "pinch inward to restore the full frame")
let previewEpisodes = (2...3).flatMap { season in
    (1...10).map { Episode(id: "s:\(season):\($0)", name: "Preview", season: season, number: $0) }
}
let firstSeason = (1...10).map { Episode(id: "s:1:\($0)", name: "Episode", season: 1, number: $0) }
let second = Episode(id: "s:2:1", name: "Full", season: 2, number: 1)
let merged = Episode.merging([second] + firstSeason, with: previewEpisodes)
check(merged.count == 30 && merged.first?.id == "s:1:1", "restore season one from full metadata and keep cached seasons")
check(merged[10].name == "Full", "prefer full episode records without duplicates")
let special = Episode(id: "s:0:1", name: "Special", season: 0, number: 1)
check(Episode.ordered([special] + merged).last == special, "specials do not replace the first episode")
let legacy = try JSONDecoder().decode(Show.self, from: JSONEncoder().encode(feature))
check(legacy.name == feature.name && legacy.popularity == nil, "catalogue without ranking fields decodes")
let silo = Show(id: "tv", name: "Silo", type: "series", year: "2023", summary: "A sheriff investigates an underground bunker", genres: ["Mystery", "Drama"], credits: ["Rebecca Ferguson"], popularity: 3.6, rating: 8.1)
let film = Show(id: "film", name: "Silo", year: "2019", genres: ["Drama"], popularity: 0.03)
let unrelated = Show(id: "other", name: "Mystery Train", genres: ["Comedy"], popularity: 200)
let partial = Show(id: "partial", name: "Silom", popularity: 100)
let mankind = Show(id: "mankind", name: "For All Mankind", type: "series", genres: ["Drama", "Sci-Fi"])
let broad = Show(id: "broad", name: "Free for All")
let franchise = Show(id: "games", name: "The Hunger Games: Catching Fire")
let mandy = Show(id: "mandy", name: "Georgie & Mandy’s First Marriage")
let group = Shelf(id: "results", name: "Results", shows: [film, unrelated, partial, silo, broad, mankind, franchise, mandy])
func searchIDs(_ q: String) -> [String] {
    Discovery.search(q, local: [partial, film], shelves: [group]).map(\.id)
}
check(searchIDs("silo") == ["tv", "film", "partial"], "rank exact titles by popularity, remove unrelated and duplicate results")
check(searchIDs("silo 2019") == ["film"], "disambiguate a title by release year")
check(searchIDs("For all") == ["mankind", "broad"], "prioritise an ordered phrase at the start of a title")
check(searchIDs("georgie and mandys") == ["mandy"], "handle ampersands and apostrophes")
check(searchIDs("hunger games") == ["games"], "match a franchise without its leading article")
check(searchIDs("Rebecca Ferguson") == ["tv"], "keep cast searches working")
check(searchIDs("     ").isEmpty, "ignore empty search terms")
let mystery = Show(id: "mystery", name: "Underground", type: "series", summary: "A sheriff enters an underground bunker", genres: ["Drama", "Mystery"])
let comic = Show(id: "comic", name: "Stand Up", genres: ["Comedy"])
let pool = [unrelated, film, silo, mystery, comic, mystery]
check(Discovery.related(to: silo, in: pool).map(\.id) == ["mystery", "film"], "rank matching themes and genres above a broad genre with no unrelated padding")
check(Discovery.related(to: unrelated, in: pool).map(\.id) == ["comic"], "different seeds give different recommendations")
check(!Discovery.related(to: silo, in: pool, ratings: ["mystery": 1]).contains(mystery), "exclude poorly rated titles")
let genreURL = try a.endpoint("catalog", "movie", "list", genre: "Sci-Fi & Fantasy")
check(genreURL.absoluteString.hasSuffix("genre=Sci-Fi%20%26%20Fantasy.json"), "encode genre filters")
let numbered = Shelf(id: "number", name: "Sequels", shows: [
    Show(id: "two", name: "The Hunger Games: Mockingjay - Part 2"), franchise,
    Show(id: "otherNumber", name: "The Hunger Games: 25th Anniversary")
])
check(Discovery.search("hunger games 2", local: [], shelves: [numbered]).map(\.id) == ["two", "games"],
      "numbered search matches whole numbers and provider-ranked subtitled sequels")
try checkEpisodeControls()
try checkTV()
try checkProfiles()
try checkShelf()
checkAudio()
checkHome()
try await checkPlayback()
try await checkWatchlists()
try await checkStremioImport()
print(count, "checks passed")
