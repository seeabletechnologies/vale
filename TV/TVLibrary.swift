import Combine
import Foundation
import TVServices

@MainActor final class TVLibrary: ObservableObject {
    @Published var profile: TVProfile { didSet { persist() } }
    @Published private(set) var roster: TVRoster
    // The profile screen covers everything else while this is true.
    @Published private(set) var choosing = false
    // Back leaves the profile screen only when it was opened from inside a profile.
    @Published private(set) var canReturn = false
    @Published var tab = TVTab.home
    @Published var shelves: [Shelf] = []
    var homeSession = HomeSession()
    private var loadedAddons = [Addon]()
    private var loadedHidden = [String]()
    var cataloguesChanged: Bool { loadedAddons != profile.addons || loadedHidden != profile.hidden }
    @Published private(set) var catalogued: Date?
    @Published var loading = false
    @Published var notice: String?
    @Published var playback: TVRequest?
    @Published var path: [Show] = []
    @Published var sourceEntry: Entry?
    @Published var settings = false
    private var generation = 0
    private var syncTask: Task<Void, Never>?
    private var left: Date?
    private var shelf: TVShelf?
    weak var player: TVPlayer?
    private let vault: TVVault?
    var preview: Bool { vault == nil }
    // Trakt and Simkl watchlists of the open profile. A change to them redraws the views.
    let watch: Watchlists
    private var watchRelay: AnyCancellable?

    init(preview: Bool = false) {
        guard !preview else {
            vault = nil
            roster = TVRoster()
            profile = TVProfile()
            watch = .preview
            return
        }
        let vault = TVVault(store: .standard)
        let (roster, isNew) = vault.open()
        self.vault = vault
        self.roster = roster
        profile = vault.load(roster.current, shared: roster.shared)
        watch = Watchlists(owner: Self.owner(roster.current.id), allowed: !roster.current.kids)
        // Show the profile screen once after installing or updating, so people find it.
        choosing = isNew || roster.asks
        watchRelay = watch.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
    static func owner(_ id: String) -> String { "tv." + id }
    var member: TVMember { roster.current }
    var kids: Bool { member.kids }

    func persist() {
        if roster.shared != profile.shared { roster.shared = profile.shared }
        guard let vault else { return }
        if !vault.save(profile, for: roster.current.id, roster: roster) {
            notice =
                "Vale has used all the storage tvOS allows. Remove an add-on, a profile or some saved titles to save changes."
        }
        shelve()
    }

    // MARK: Top Shelf

    // Progress changes every few seconds while playing. Nobody can see the Top Shelf until Vale is left,
    // so write straight away only when the tiles themselves change.
    func shelve() {
        guard !preview else { return }
        let new = TVShelf(profile, roster: roster)
        if let shelf, new == shelf || (left == nil && new.sameTiles(as: shelf)) { return }
        shelf = new
        TVShelfStore.write(new)
        TVTopShelfContentProvider.topShelfContentDidChange()
    }
    // A tile opens the profile it came from. Anything stale or locked falls back to the normal launch.
    func resume(_ url: URL) -> Entry? {
        guard let (person, entry) = roster.resumeTarget(url, load: preferences(of:)) else { return nil }
        let switching = person.id != member.id
        // stop() saves progress. Finish under the old profile even for the same episode.
        if switching { player?.stop() }
        if choosing || switching {
            enter(person)
            reveal()
        }
        left = nil
        return entry
    }

    // MARK: Profiles

    // Leave the open page alone: closing it at the same moment leaves the remote without a focused button.
    func chooseProfile() {
        canReturn = true
        choosing = true
    }
    func returnToProfile() {
        guard canReturn else { return }
        choosing = false
    }
    // Load first and reveal separately, so the profile screen can finish its animation.
    func enter(_ person: TVMember) {
        guard let person = roster.member(person.id) else { return }
        if person.id != roster.current.id || profile.kids != person.kids {
            persist()
            syncTask?.cancel()
            roster.select(person.id)
            profile = vault?.load(person, shared: roster.shared) ?? TVProfile(kids: person.kids)
            homeSession = HomeSession()
            catalogued = nil
            shelves = []
            tab = .home
        }
        // Add-ons may have changed if Settings was open.
        let stale = shelves.isEmpty || cataloguesChanged
        settings = false
        path = []
        canReturn = true
        watch.open(owner: Self.owner(member.id), allowed: !member.kids)
        sync()
        syncWatchlists()
        if stale { Task { await update() } }
    }
    func reveal() { choosing = false }
    // Ask again after a long break, unless something is still playing.
    func moved(active: Bool) {
        if active {
            if let left, Date().timeIntervalSince(left) > 1800, roster.asks, playback == nil {
                sourceEntry = nil
                chooseProfile()
                canReturn = false
            }
            left = nil
            if !choosing {
                sync()
                syncWatchlists()
            }
        } else {
            if left == nil { left = Date() }
            persist()
        }
    }
    func unlock(_ id: String, _ pin: String) -> TVLock.Answer {
        guard var person = roster.member(id), var lock = person.lock else { return .open }
        let answer = lock.answer(pin)
        person.lock = lock
        roster.update(person)
        persist()
        return answer
    }
    func preferences(of person: TVMember) -> TVProfile {
        person.id == member.id ? profile : vault?.load(person, shared: roster.shared) ?? TVProfile()
    }
    func add(name: String, avatar: TVAvatar, kids: Bool, lock: TVLock?) -> String? {
        guard let person = roster.add(name: name, avatar: avatar, kids: kids, lock: lock) else { return nil }
        persist()
        return person.id
    }
    func save(_ person: TVMember, preferences: TVProfile, lockAdds: Bool) {
        roster.lockAdds = lockAdds
        roster.update(person)
        if person.id == member.id {
            profile = preferences
        } else {
            persist()
            if vault?.save(preferences, for: person.id, roster: roster) == false {
                notice = "Vale has no storage left for these changes."
            }
        }
    }
    func removeLock(_ id: String) {
        guard var person = roster.member(id) else { return }
        person.lock = nil
        roster.update(person)
        persist()
    }
    func delete(_ id: String) {
        let wasOpen = member.id == id
        if wasOpen { syncTask?.cancel() }
        guard roster.remove(id) else { return }
        vault?.delete(id)
        if !preview { Watchlists.forget(owner: Self.owner(id)) }
        if wasOpen {
            profile = vault?.load(member, shared: roster.shared) ?? TVProfile()
            homeSession = HomeSession()
            catalogued = nil
            shelves = []
            tab = .home
            canReturn = false
            watch.open(owner: Self.owner(member.id), allowed: !member.kids)
            Task { await update() }
        } else {
            persist()
        }
    }

    // MARK: Catalogues

    var samples: [Show] { kids ? [TVKids.sample] : Show.samples }
    var titles: [Show] { (shelves.flatMap(\.shows) + profile.saved + watch.shows + samples).unique() }
    var feature: Show {
        let shows = shelves.first?.shows ?? []
        if kids { return shows.first { $0.backdrop != nil } ?? shows.first ?? TVKids.sample }
        return shows.first ?? .bunny
    }
    func update() async {
        guard !preview else { return }
        generation += 1
        let current = generation
        loading = true
        let addons = profile.addons, hidden = profile.hidden
        let result =
            kids ? await TVKids.load(profile.addons) : await API.shelves(profile.addons, hidden: profile.hidden)
        guard current == generation else { return }
        if result.isEmpty && !shelves.isEmpty {
            // A temporary outage must not replace the last good rows with sample films.
            let enabled = profile.addons.filter(\.enabled)
            if kids {
                if !enabled.contains(where: { $0.manifest == Addon.defaults[0].manifest }) { shelves = [] }
            } else {
                let active = Set(enabled.flatMap { a in a.catalogs.map { a.id + $0.id } })
                shelves.removeAll { !active.contains($0.id) || profile.hidden.contains($0.id) }
            }
        } else {
            shelves = result
        }
        loadedAddons = addons
        loadedHidden = hidden
        catalogued = Date()
        loading = false
    }
    // iCloud holds one history per person signed in to the TV, so only the main profile uses it.
    func sync() {
        guard profile.sync, member.id == TVRoster.mainID, ProgressCloud.configured, !preview else { return }
        syncTask?.cancel()
        syncTask = Task {
            do {
                let other = try await ProgressCloud.shared.merge(profile.history)
                guard !Task.isCancelled, profile.sync, member.id == TVRoster.mainID else { return }
                profile.history = Array((profile.history + other).sorted { $0.date > $1.date }.unique().prefix(80))
            } catch {
                if !Task.isCancelled {
                    notice = "Couldn’t sync with iCloud. Your progress is saved on this Apple TV."
                }
            }
        }
    }
    // Read-only imports have their own rows and can still be saved locally.
    func listed(_ show: Show) -> Bool { profile.saved.contains { $0.id == show.id } || watch.editableContains(show) }
    func toggle(_ show: Show) {
        if listed(show) {
            profile.saved.removeAll { $0.id == show.id }
            Task { [owner = watch.owner] in
                guard owner == watch.owner else { return }
                if let problem = await watch.remove(show), owner == watch.owner { notice = problem }
            }
        } else {
            profile.saved.insert(TVProfile.bookmark(show), at: 0)
            Task { [owner = watch.owner] in
                guard owner == watch.owner else { return }
                if let problem = await watch.add(show), owner == watch.owner { notice = problem }
            }
        }
    }
    /// Checks the watchlists when Vale opens, a profile opens or a list appears. Never on a timer.
    func syncWatchlists(force: Bool = false) {
        guard !preview else { return }
        Task { if let problem = await watch.sync(force: force) { notice = problem } }
    }
    func play(_ entry: Entry, _ stream: Stream? = nil) {
        playback = TVRequest(entry: entry, source: stream)
    }
    func play(_ show: Show) { play(profile.preferred(show)) }
    func open(_ show: Show) { path.append(show) }
    func remember(_ query: String) {
        guard !query.clean.isEmpty else { return }
        profile.recent = Array(
            ([String(query.clean.prefix(100))] + profile.recent.filter { $0 != query.clean }).prefix(8))
    }
    func automatic(_ entry: Entry) async throws -> Stream {
        let sources = await API.sources(entry, profile.addons)
        return try profile.bestSource(sources)
    }
}

#if DEBUG
    extension TVLibrary {
        // Sample people for the Xcode canvas.
        func previewProfiles() {
            var main = roster.main
            main.name = "Alex"
            roster.update(main)
            _ = roster.add(name: "Sam", avatar: .octopus, kids: false, lock: TVLock(pin: "1234"))
            _ = roster.add(name: "Robin", avatar: .dino, kids: true)
            choosing = true
        }
    }
#endif
