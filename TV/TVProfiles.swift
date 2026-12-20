import Foundation

enum TVAvatar: String, Codable, CaseIterable {
    case fox, owl, panda, frog, cat, bear, robot, astronaut, ghost, alien, octopus, penguin, lion, dino, bunny
    var title: String { rawValue.capitalized }
}

// A four-digit lock keeps people in the same home out of a profile. It does not encrypt anything.
struct TVLock: Codable, Equatable {
    enum Answer: Equatable {
        case open, wrong
        case wait(Int)
    }
    static let tries = 5
    static let pause = 30.0
    private let salt: String
    private let hash: String
    private var misses = 0
    private var until: Date?
    init?(pin: String) {
        guard Self.valid(pin) else { return nil }
        salt = UUID().uuidString
        hash = (salt + pin).digest
    }
    static func valid(_ pin: String) -> Bool {
        pin.utf8.count == 4 && pin.utf8.allSatisfy { (48...57).contains($0) }
    }
    mutating func answer(_ pin: String, now: Date = Date()) -> Answer {
        if let until, until > now, until.timeIntervalSince(now) <= Self.pause {
            return .wait(Int(ceil(until.timeIntervalSince(now))))
        }
        until = nil
        if (salt + pin).digest == hash {
            misses = 0
            return .open
        }
        misses += 1
        guard misses >= Self.tries else { return .wrong }
        misses = 0
        until = now.addingTimeInterval(Self.pause)
        return .wait(Int(Self.pause))
    }
}

struct TVMember: Codable, Equatable, Identifiable {
    let id: String
    var name: String
    var avatar: TVAvatar
    var kids = false
    var lock: TVLock?
    static func tidy(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        return String(words.prefix(20)).clean
    }
}

// Manually installed household sources are shared. Stremio imports stay with the importing member.
struct TVShared: Codable, Equatable {
    var addons = Addon.defaults
    var torrentMode: TVTorrentMode?
    var server = ""
    var buffer = 15
    var quality = 0
}

extension TVProfile {
    mutating func importStremio(_ selected: [Addon]) {
        guard kids != true else { return }
        for var addon in selected where !addons.contains(where: { $0.id == addon.id }) {
            addon.profileOnly = true
            addons.append(addon)
        }
    }

    var shared: TVShared {
        get {
            TVShared(
                addons: addons.filter { $0.profileOnly != true }, torrentMode: torrentMode, server: server, buffer: buffer, quality: quality)
        }
        set {
            let personal = addons.filter { $0.profileOnly == true }
            let privateIDs = Set(personal.map(\.id))
            addons = newValue.addons.filter { $0.profileOnly != true && !privateIDs.contains($0.id) } + personal
            torrentMode = newValue.torrentMode
            server = newValue.server
            buffer = newValue.buffer
            quality = newValue.quality
        }
    }
}

struct TVRoster: Codable, Equatable {
    static let limit = 5
    static let mainID = "1"
    private(set) var members: [TVMember]
    private(set) var last: String
    var lockAdds = false
    var shared = TVShared()
    init() {
        members = [TVMember(id: Self.mainID, name: "Profile 1", avatar: .fox)]
        last = Self.mainID
    }
    var valid: Bool {
        members.first?.id == Self.mainID && members.count <= Self.limit
            && Set(members.map(\.id)).count == members.count && members.allSatisfy { !$0.id.isEmpty }
    }
    var main: TVMember { members[0] }
    var current: TVMember { member(last) ?? main }
    var full: Bool { members.count >= Self.limit }
    // Opening the app goes straight to Home when there is nothing to choose and nothing to unlock.
    var asks: Bool { members.count > 1 || main.lock != nil }
    var addNeedsPin: Bool { lockAdds && main.lock != nil }
    var nextAvatar: TVAvatar {
        TVAvatar.allCases.first { icon in !members.contains { $0.avatar == icon } } ?? .fox
    }
    func member(_ id: String) -> TVMember? { members.first { $0.id == id } }
    // A cached Home Screen tile may outlive its episode, its profile or a change of PIN.
    // Resolve it without opening the profile or interrupting the current player.
    func resumeTarget(_ url: URL, load: (TVMember) -> TVProfile) -> (TVMember, Entry)? {
        guard let target = TVShelf.target(url), let person = member(target.profile), person.lock == nil,
            let match = load(person).watching.prefix(TVShelf.tileLimit).first(where: { $0.id == target.id })
        else { return nil }
        return (person, match.entry)
    }
    mutating func select(_ id: String) {
        if member(id) != nil { last = id }
    }
    mutating func add(name: String, avatar: TVAvatar, kids: Bool, lock: TVLock? = nil) -> TVMember? {
        let name = TVMember.tidy(name)
        guard !full, !name.isEmpty else { return nil }
        let person = TVMember(id: UUID().uuidString, name: name, avatar: avatar, kids: kids, lock: lock)
        members.append(person)
        return person
    }
    mutating func update(_ person: TVMember) {
        guard let i = members.firstIndex(where: { $0.id == person.id }) else { return }
        var copy = person
        copy.name = TVMember.tidy(person.name).or(members[i].name)
        // Kids is fixed when the profile is made, so it cannot be switched off from inside it.
        copy.kids = members[i].kids
        members[i] = copy
        if main.lock == nil { lockAdds = false }
    }
    // As on Netflix, the main profile stays and others are deleted from it or from themselves.
    func canDelete(_ id: String) -> Bool {
        id != Self.mainID && member(id) != nil && (current.id == id || current.id == Self.mainID)
    }
    mutating func remove(_ id: String) -> Bool {
        guard id != Self.mainID, member(id) != nil else { return false }
        members.removeAll { $0.id == id }
        if last == id { last = Self.mainID }
        return true
    }
}

// tvOS gives apps about 500 KB of storage that it will not evict. All profiles share it.
struct TVVault {
    static let rosterKey = "ValeTV.Household.1"
    static let capacity = 450_000
    let store: UserDefaults
    // The first profile keeps the key that earlier versions used for their only profile.
    static func key(_ id: String) -> String { "ValeTV.Profile." + id }

    func open() -> (roster: TVRoster, isNew: Bool) {
        if let data = store.data(forKey: Self.rosterKey),
            let roster = try? JSONDecoder().decode(TVRoster.self, from: data), roster.valid
        {
            return (roster, false)
        }
        var roster = TVRoster()
        if let data = store.data(forKey: Self.key(TVRoster.mainID)), let old = try? TVProfile.unpack(data) {
            roster.shared = old.shared
        }
        return (roster, true)
    }
    func load(_ person: TVMember, shared: TVShared) -> TVProfile {
        var profile = TVProfile()
        if let data = store.data(forKey: Self.key(person.id)), let saved = try? TVProfile.unpack(data) {
            profile = saved
        }
        profile.shared = shared
        profile.kids = person.kids
        return profile
    }
    func save(_ profile: TVProfile, for id: String, roster: TVRoster) -> Bool {
        var copy = profile
        if id != TVRoster.mainID {
            copy.shared = TVShared()
            copy.addons = profile.addons.filter { $0.profileOnly == true }
        }
        guard let data = try? copy.packed(), let list = try? JSONEncoder().encode(roster) else { return false }
        let others = roster.members.filter { $0.id != id }.reduce(0) {
            $0 + (store.data(forKey: Self.key($1.id))?.count ?? 0)
        }
        guard others + data.count + list.count < Self.capacity else { return false }
        store.set(data, forKey: Self.key(id))
        store.set(list, forKey: Self.rosterKey)
        return true
    }
    func delete(_ id: String) {
        guard id != TVRoster.mainID else { return }
        store.removeObject(forKey: Self.key(id))
    }
}

extension TVShelf {
    static let tileLimit = 10
    // The Home Screen has no PIN, so a locked profile shows nothing there.
    init(_ profile: TVProfile, roster: TVRoster) {
        let person = roster.current
        self.profile = person.id
        guard person.lock == nil else { return }
        heading = "Continue Watching" + (roster.members.count > 1 ? " for " + person.name : "")
        items = profile.watching.prefix(Self.tileLimit).map { item in
            let show = item.entry.show
            let ep = item.entry.ep
            let code = ep.season == 0 ? "Special \(ep.number)" : "S\(ep.season) E\(ep.number)"
            return Item(
                id: item.id, title: show.series && ep.number > 0 ? "\(show.name) · \(code)" : show.name,
                art: [ep.image, show.backdrop ?? "", show.poster].first { $0.hasPrefix("art") || $0.web != nil } ?? "",
                progress: item.fraction)
        }
    }
}

// Catalogues carry genres but no age ratings. Show a title only when its genres support it.
enum TVKids {
    private static let blocked: Set<String> = [
        "horror", "thriller", "crime", "war", "romance", "film-noir", "adult", "erotic", "reality-tv", "talk-show",
    ]
    static let sample = Show.bunny
    // Much adult animation has no Family tag, so animation also has to come from the Family list.
    static func allows(_ show: Show, inFamilyList: Bool = false) -> Bool {
        let genres = Set(show.genres.map { $0.lowercased() })
        guard genres.isDisjoint(with: blocked) else { return false }
        return !genres.isDisjoint(with: ["family", "kids", "children"])
            || (inFamilyList && genres.contains("animation"))
    }
    static func shelves(films: [Show], series: [Show]) -> [Shelf] {
        func animated(_ show: Show) -> Bool { show.genres.contains { $0.lowercased() == "animation" } }
        let films = films.unique().filter { allows($0, inFamilyList: true) }
        let series = series.unique().filter { allows($0, inFamilyList: true) }
        return [
            Shelf(id: "kids.films.animated", name: "Animated Films", shows: films.filter(animated)),
            Shelf(id: "kids.series.animated", name: "Cartoons", shows: series.filter(animated)),
            Shelf(id: "kids.films", name: "Family Films", shows: films.filter { !animated($0) }),
            Shelf(id: "kids.series", name: "Family Series", shows: series.filter { !animated($0) }),
        ].filter { !$0.shows.isEmpty }
    }
    private static func family(_ type: String, _ addons: [Addon]) async -> [Show] {
        guard let provider = addons.first(where: { $0.enabled && $0.manifest == Addon.defaults[0].manifest }),
            let data = try? await API.fetch(provider.endpoint("catalog", type, "top", genre: "Family"))
        else { return [] }
        return data.rows("metas").prefix(80).compactMap(Show.parse)
    }
    static func load(_ addons: [Addon]) async -> [Shelf] {
        async let films = family("movie", addons)
        async let series = family("series", addons)
        return await shelves(films: films, series: series)
    }
    // Search results have no genres. Look each one up and leave out anything that cannot be confirmed.
    static func search(_ query: String, local: [Show], addons: [Addon]) async -> [Show] {
        let known = Discovery.search(query, local: local, shelves: [])
        let lists = await API.shelves(addons, query: query)
        let matches = Discovery.search(query, local: [], shelves: lists)
        let unknown = matches.filter { item in !known.contains { $0.id == item.id } }.prefix(14)
        let checked = await withTaskGroup(of: Show?.self) { group in
            for item in unknown {
                group.addTask {
                    let full = await API.details(item, addons)
                    return allows(full) ? full : nil
                }
            }
            var result = [Show]()
            for await item in group { if let item { result.append(item) } }
            return result
        }
        return Discovery.search(query, local: known + checked, shelves: [])
    }
}
