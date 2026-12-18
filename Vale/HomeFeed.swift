import Foundation

/// The session lives on the store, so a NavigationStack pop or rebuilding a tab
/// doesn't consume a fresh random seed. Replacing the catalogue expires all filters.
struct HomeSession {
    static let interval: TimeInterval = 30 * 60
    private var revision: Date?
    private var snapshots: [String: HomeFeed] = [:]

    static func remaining(since date: Date, now: Date = Date()) -> TimeInterval {
        max(0, min(interval, interval - now.timeIntervalSince(date)))
    }

    mutating func snapshot(revision: Date?, filter: String = "",
                           make: (HomeFeed) -> HomeFeed) -> HomeFeed {
        if self.revision == revision, let saved = snapshots[filter] { return saved }
        let previous = snapshots[filter] ?? HomeFeed()
        if self.revision != revision {
            self.revision = revision
            snapshots.removeAll()
        }
        let fresh = make(previous)
        snapshots[filter] = fresh
        return fresh
    }

    mutating func remember(_ feed: HomeFeed, filter: String = "") {
        guard let saved = snapshots[filter], saved.heroes.map(\.id) == feed.heroes.map(\.id) else { return }
        snapshots[filter] = feed
    }
}

/// A snapshot for one session. Changing slides never reorders a row under the user's finger or remote.
struct HomeFeed {
    private(set) var heroes = [Show]()
    private(set) var picks = [Show]()
    private(set) var rows = [Shelf]()
    private(set) var index = 0
    var related: Shelf?

    var current: Show? { heroes.indices.contains(index) ? heroes[index] : nil }
    var next: Show? { heroes.count > 1 ? heroes[(index + 1) % heroes.count] : nil }
    mutating func move(_ direction: Int) {
        guard heroes.count > 1 else { return }
        index = (index + direction + heroes.count) % heroes.count
    }

    init() {}

    init(
        shelves: [Shelf], saved: [Show], history: [History], ratings: [String: Int] = [:],
        previous: HomeFeed = .init(), seed: Int = .random(in: 0...Int.max)
    ) {
        let catalogue = shelves.flatMap(\.shows).unique()
        let watched = history.filter { $0.elapsed > 1 }.map(\.entry.show).unique()
        let started = Set(watched.map(\.id))
        let listed = Set(saved.map(\.id))
        let disliked = Set(ratings.compactMap { $0.value <= 2 ? $0.key : nil })
        var genres = [String: Double]()
        var people = [String: Double]()
        func note(_ show: Show, weight: Double) {
            for genre in show.genres.prefix(4) {
                genres[genre.lowercased(), default: 0] += weight
            }
            for person in show.credits.prefix(6) where !person.isEmpty {
                people[person.lowercased(), default: 0] += weight
            }
        }
        // A season of episodes counts as one signal. Never introduce a title from a
        // different catalogue (including saved adult titles on a Kids profile).
        for (i, show) in watched.prefix(20).enumerated() where !disliked.contains(show.id) {
            note(show, weight: 2 / (1 + Double(i) * 0.15))
        }
        for show in saved.prefix(24) where !disliked.contains(show.id) { note(show, weight: 1.5) }
        for show in catalogue {
            if let rating = ratings[show.id] { note(show, weight: Double(rating - 3) * 1.5) }
        }
        var scores = [String: Double]()
        for (i, item) in catalogue.enumerated() {
            let genre = item.genres.prefix(4).reduce(0.0) { $0 + (genres[$1.lowercased()] ?? 0) }
            let cast = item.credits.prefix(6).reduce(0.0) { $0 + (people[$1.lowercased()] ?? 0) }
            var hash = Hasher()
            hash.combine(seed)
            hash.combine(item.id)
            let variation = Double(hash.finalize() & 1023) / 64
            let popularity = min(7, log1p(max(0, item.popularity ?? 0)))
            let quality = min(10, max(0, item.rating ?? 6))
            let affinity = min(30, max(-18, 9 * genre)) + min(18, max(-10, cast * 7))
            scores[item.id] = affinity + quality + popularity + variation + 5 / (1 + Double(i) / 30)
        }

        // Respect the user's catalogue order. Keep chart positions intact and
        // rotate the other shelves within groups, so recent releases stay recent.
        for shelf in shelves {
            let name = shelf.name.lowercased()
            if name.hasPrefix("top ") || name.contains("chart") || name.contains("ranked") {
                rows.append(shelf)
                continue
            }
            let old = previous.rows.first { $0.id == shelf.id }
            let recent = Set((old?.shows ?? []).prefix(4).map(\.id))
            let ordered = shelf.shows.enumerated().map { i, show in
                var score = scores[show.id, default: 0] - Double(i / 16) * 100
                if recent.contains(show.id) { score -= 22 }
                if started.contains(show.id) { score -= 12 }
                if disliked.contains(show.id) { score -= 200 }
                return (show, score)
            }.sorted { $0.1 > $1.1 }.map(\.0)
            rows.append(Shelf(id: shelf.id, name: shelf.name, shows: ordered))
        }

        let eligible = catalogue.filter { !disliked.contains($0.id) }
        let fresh = eligible.filter { !started.contains($0.id) }
        let recent = Set((previous.heroes + previous.picks.prefix(6)).map(\.id))
        let candidates = (fresh.isEmpty ? eligible : fresh).map { item in
            var score = scores[item.id, default: 0]
            if recent.contains(item.id) { score -= 20 }
            if listed.contains(item.id) { score -= 5 }
            if item.backdrop != nil { score += 8 } else if item.poster.isEmpty { score -= 30 }
            return (item, score)
        }.sorted { $0.1 > $1.1 }.map(\.0)

        // Alternate formats when both are available, including for people with no history yet.
        var films = candidates.filter { !$0.series }[...]
        var series = candidates.filter(\.series)[...]
        var wantSeries = candidates.first?.series ?? false
        if let last = previous.current, last.id == candidates.first?.id {
            wantSeries.toggle()
            if films.first?.id == last.id, films.count > 1 { films.swapAt(films.startIndex, films.startIndex + 1) }
            if series.first?.id == last.id, series.count > 1 {
                series.swapAt(series.startIndex, series.startIndex + 1)
            }
        }
        while heroes.count < 6 && (!films.isEmpty || !series.isEmpty) {
            let useSeries = films.isEmpty || (wantSeries && !series.isEmpty)
            heroes.append(useSeries ? series.removeFirst() : films.removeFirst())
            wantSeries = !useSeries
        }
        let shown = Set(heroes.map(\.id)).union(listed).union(started)
        picks = Array(candidates.lazy.filter { !shown.contains($0.id) }.prefix(18))
    }
}
