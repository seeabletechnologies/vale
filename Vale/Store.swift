import AVFoundation
import Combine
import Network
import SwiftUI

struct Preferences: Codable {
    var addons = Addon.defaults
    var hidden: [String] = []
    var saved: [Show] = []
    var history: [History] = []
    var recent: [String] = []
    var downloads: [Download] = []
    var imports: [Show] = []
    var mode = "Forced Only"
    var syncProgress: Bool?
    var overrides = [String: String]()
    var language = "en"
    var audio = "en"
    var findSubs = true
    var subSize = 19.0
    var subBackground = true
    var wifiOnly = true
    var travel = false
    var autoNext = true
    // Optional storage keeps profiles from older versions decodable.
    private var savedEpisodeOptions: EpisodeOptions?
    var episodeOptions: EpisodeOptions {
        get { savedEpisodeOptions ?? EpisodeOptions() }
        set { savedEpisodeOptions = newValue }
    }
    var autoplayTrailers = false
    var keep = 2
    var removeWatched = false
    var preferred = "Automatic"
    var mobile = 1080
    var wifi = 0
    var offline = 1080
    var cellMinutes = 15
    var wifiMinutes = 30
    var travelMinutes = 45
    var cacheGB = 10
    var peerAllowed = false
    var minBuffer = 0
    var ratings = [String: Int]()
}
struct Playback: Identifiable {
    let entry: Entry
    var stream: Stream?
    var prepared: PreparedStream?
    var id = UUID()
}
struct Download: Codable, Identifiable {
    var entry: Entry
    var id: String { entry.id }
    var name: String = ""
    var state = "Queued"
    var progress = 0.0
    var bytes: Int64 = 0
    var failure: String?
    var chosen: Stream?
    var resolution: Int?
    var timing: EpisodeTiming?
    var file: URL { Disk.folder.appending(path: name) }
    var ready: Bool { state == "Ready" && !name.isEmpty && FileManager.default.fileExists(atPath: file.path) }
}
enum Disk {
    static let folder: URL = {
        var folder = URL.applicationSupportDirectory.appending(path: "Vale", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        return folder
    }()
    static func get<T: Decodable>(_ name: String, _ fallback: T) -> T {
        guard let data = try? Data(contentsOf: folder.appending(path: name)),
            let value = try? JSONDecoder().decode(T.self, from: data)
        else { return fallback }
        return value
    }
    static func put<T: Encodable>(_ name: String, _ value: T) {
        if let data = try? JSONEncoder().encode(value) {
            try? data.write(
                to: folder.appending(path: name),
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
    static func subs(_ e: Entry) -> URL { folder.appending(path: e.id.digest + ".captions") }
    static func cover(_ s: String) -> URL { folder.appending(path: s.digest + ".cover") }
}
@MainActor final class Store: ObservableObject {
    @Published var prefs: Preferences = Disk.get("profile", Preferences()) {
        didSet {
            save?.cancel()
            save = Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                let snapshot = prefs
                writer.async { Disk.put("profile", snapshot) }
            }
        }
    }
    @Published var shelves: [Shelf] = Disk.get("catalogues", [Shelf]())
    @Published var playback: Playback?
    @Published var online = false
    @Published var cellular = false
    @Published var message: String?
    @Published var addURL: String?
    var homeSession = HomeSession()
    @Published private(set) var catalogued: Date?
    @Published var refreshing = false
    @Published var offlineNotice = false
    private var save: Task<Void, Never>?
    // A long series can contribute hundreds of episodes to the history JSON.
    // Encode periodic progress off the UI thread and serialize it with final saves.
    private let writer = DispatchQueue(label: "vale.persistence", qos: .utility)
    let network = NWPathMonitor()
    lazy var transfers = Transfers(owner: self)
    // Trakt and Simkl watchlists. A change to them redraws every view that watches the store.
    let watch = Watchlists(owner: "phone")
    private var watchRelay: AnyCancellable?
    init() {
        watchRelay = watch.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
    private var started = false
    private var generation = 0
    var titles: [Show] {
        (prefs.imports + shelves.flatMap(\.shows) + Show.samples + prefs.saved + watch.shows).unique()
    }
    var seenTitles: Set<String> {
        Set(prefs.history.filter { $0.fraction >= 0.96 }.map { $0.entry.show.id })
    }
    var watching: [History] { prefs.history.filter { $0.fraction < 0.96 && $0.elapsed > 1 } }
    var minutes: Int { prefs.travel ? prefs.travelMinutes : cellular ? prefs.cellMinutes : prefs.wifiMinutes }
    var quality: Int { cellular || prefs.travel ? prefs.mobile : prefs.wifi }
    private var cloudTask: Task<Void, Never>?
    func sync() {
        guard prefs.syncProgress == true else { return }
        cloudTask?.cancel()
        cloudTask = Task {
            do {
                let result = try await ProgressCloud.shared.merge(prefs.history)
                guard !Task.isCancelled && prefs.syncProgress == true else { return }
                let combined = (prefs.history + result).sorted { $0.date > $1.date }.unique()
                prefs.history = Array(combined.prefix(100))
            } catch {
                if !Task.isCancelled {
                    message =
                        "iCloud sync failed. Your watch history is still saved locally. Check iCloud and the signing entitlements."
                }
            }
        }
    }
    func begin() {
        guard !started else { return }
        started = true
        try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: "Playback"))
        network.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let wasOnline = self.online
                self.cellular = path.usesInterfaceType(.cellular) || path.isExpensive
                self.online = path.status == .satisfied
                if self.cellular && self.prefs.wifiOnly { self.transfers.enforceWiFi() }
                if self.online && !wasOnline && !self.refreshing
                    && (self.offlineNotice || self.catalogued.map { HomeSession.remaining(since: $0) == 0 } ?? true) {
                    Task { await self.refresh() }
                }
                self.transfers.pump()
            }
        }
        network.start(queue: DispatchQueue(label: "vale.network"))
        transfers.restore()
        sync()
        syncWatchlists()
    }
    func flush() {
        save?.cancel()
        let snapshot = prefs
        writer.sync { Disk.put("profile", snapshot) }
    }
    func refresh() async {
        generation += 1
        let id = generation
        refreshing = true
        let list = await API.shelves(prefs.addons, hidden: prefs.hidden)
        guard generation == id else { return }
        refreshing = false
        offlineNotice = list.isEmpty && prefs.addons.contains { $0.enabled && !$0.catalogs.isEmpty }
        if !list.isEmpty || !offlineNotice {
            shelves = list
        } else {
            let active = Set(prefs.addons.filter(\.enabled).flatMap { a in a.catalogs.map { a.id + $0.id } })
            shelves.removeAll { !active.contains($0.id) || prefs.hidden.contains($0.id) }
        }
        catalogued = Date()
        let snapshot = shelves
        writer.async { Disk.put("catalogues", snapshot) }
    }
    func planned(_ show: Show) -> Entry {
        if let h = prefs.history.first(where: { $0.entry.show.id == show.id }) {
            let current = Entry(show: show, ep: show.episodes.first { $0.id == h.id } ?? h.entry.ep)
            if h.fraction >= 0.96, let next = current.next ?? h.entry.next { return next }
            return current
        }
        return Entry(show: show, ep: show.first)
    }
    func mark(_ entry: Entry, time: Double, total: Double) {
        guard time.isFinite, total.isFinite, time >= 0, total > 0 else { return }
        var history = prefs.history.filter { $0.id != entry.id }
        history.insert(History(entry: entry, elapsed: time, length: total), at: 0)
        prefs.history = Array(history.prefix(100))
    }
    // Read-only imports have their own rows and can still be saved locally.
    func listed(_ s: Show) -> Bool { prefs.saved.contains { $0.id == s.id } || watch.editableContains(s) }
    func saveShow(_ s: Show) {
        if listed(s) {
            prefs.saved.removeAll { $0.id == s.id }
            Task { [owner = watch.owner] in
                guard owner == watch.owner else { return }
                if let problem = await watch.remove(s), owner == watch.owner { message = problem }
            }
        } else {
            prefs.saved.insert(s, at: 0)
            Task { [owner = watch.owner] in
                guard owner == watch.owner else { return }
                if let problem = await watch.add(s), owner == watch.owner { message = problem }
            }
        }
    }
    /// Checks the watchlists when the app opens or a list appears. Pull to refresh forces a check.
    func syncWatchlists(force: Bool = false) {
        Task { if let problem = await watch.sync(force: force) { message = problem } }
    }
    func downloaded(_ e: Entry) -> Download? { prefs.downloads.first { $0.id == e.id && $0.ready } }
    func play(_ e: Entry, _ source: Stream? = nil, prepared: PreparedStream? = nil) {
        playback = Playback(entry: e, stream: source, prepared: prepared)
    }
    func automatic(_ e: Entry, download: Bool = false, resolution: Int? = nil) async throws -> Stream {
        if !download, let d = downloaded(e) { return Stream(url: d.file.absoluteString, provider: "Downloads") }
        let list = await API.sources(e, prefs.addons)
        let limit = download ? (resolution ?? prefs.offline) : quality
        let choices = list.filter { prefs.peerAllowed || !$0.torrent }.filter {
            !download || $0.url.web?.pathExtension != "m3u8"
        }
        if let best = choices.max(by: {
            $0.rank(limit: limit, prefer: prefs.preferred) < $1.rank(limit: limit, prefer: prefs.preferred)
        }) {
            return best
        }
        if list.contains(where: \.torrent) && !prefs.peerAllowed {
            throw Problem("Enable peer-to-peer playback in Library → Playback to use torrent sources.")
        }
        throw Problem(
            "No compatible source returned. Install a streaming add-on in Library → Add-ons or try another title.")
    }
    func queue(_ e: Entry, chosen: Stream? = nil) {
        guard !prefs.downloads.contains(where: { $0.id == e.id }), e.ep.available else { return }
        prefs.downloads.append(Download(entry: e, chosen: chosen, resolution: prefs.offline))
        transfers.pump()
    }
    func smart(_ e: Entry) {
        guard downloaded(e) != nil, prefs.keep > 0 else { return }
        var next = e.next
        for _ in 0..<prefs.keep {
            if let current = next {
                queue(current)
                next = current.next
            }
        }
    }
    func handle(_ url: URL) {
        if url.scheme == "stremio" { addURL = url.absoluteString }
        if url.scheme == "magnet" { addURL = url.absoluteString }
    }
    func importLink(_ raw: String) throws {
        guard let u = URL(string: raw), raw.web != nil || raw.hasPrefix("magnet:?") else {
            throw Problem("Enter an HTTPS media URL or magnet link.")
        }
        let name =
            URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "dn" }?.value
            ?? (u.scheme == "magnet"
                ? "Magnet " + String(raw.digest.prefix(6))
                : u.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? "Video")
        let show = Show(
            id: "vale:" + raw.digest, name: name.or("Video"), genres: [u.scheme == "magnet" ? "Torrent" : "Direct"],
            link: raw)
        prefs.imports = ([show] + prefs.imports).unique()
    }
    func local(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let id = "vale:" + UUID().uuidString
        let name = id.digest + "." + url.pathExtension
        try FileManager.default.copyItem(at: url, to: Disk.folder.appending(path: name))
        let show = Show(id: id, name: url.deletingPathExtension().lastPathComponent, genres: ["Local file"])
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        prefs.downloads.insert(
            Download(
                entry: Entry(show: show, ep: show.first), name: name, state: "Ready", progress: 1,
                bytes: Int64(size)), at: 0)
        prefs.imports.insert(show, at: 0)
    }
}
