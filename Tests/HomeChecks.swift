import Foundation

func checkHome() {
    let films = (0..<24).map { Show(id: "f\($0)", name: "Film \($0)", genres: ["Comedy"]) }
    let series = (0..<16).map { Show(id: "s\($0)", name: "Series \($0)", type: "series", genres: ["Drama"]) }
    let chart = Shelf(id: "chart", name: "Top 10", shows: Array(films.prefix(10)))
    let shelf = Shelf(id: "films", name: "Trending Now", shows: films)
    let rows = [shelf, chart, Shelf(id: "series", name: "Popular Series", shows: series)]
    var home = HomeFeed(shelves: rows, saved: [], history: [], seed: 1)
    check(home.heroes.count == 6 && home.heroes.unique().count == 6, "distinct featured titles across feeds")
    check(zip(home.heroes, home.heroes.dropFirst()).allSatisfy { $0.series != $1.series },
          "alternate films and series on a new profile")
    check(home.picks.count == 18 && (home.heroes + home.picks).unique().count == 24, "no hero repeats in More for You")
    let original = home.current
    let next = home.next
    home.move(1)
    check(home.current == next, "preload targets the next slide")
    home.move(-1)
    home.move(-1)
    check(home.current == home.heroes.last && home.next == original, "wrap in either direction")
    home.move(1)
    check(home.current == original, "cycle returns to the original title")
    let changed = HomeFeed(shelves: rows, saved: [], history: [], previous: home, seed: 1)
    check(changed.current != original && changed.picks != home.picks, "new picks with identical catalogue responses")
    check(changed.rows.map(\.id) == rows.map(\.id) && changed.rows[1].shows == chart.shows,
          "preserve custom catalogue order and the chart ranking")
    check(changed.rows[0].shows.first != home.rows[0].shows.first &&
            Set(changed.rows[0].shows) == Set(films), "refresh recommendations without losing catalogue titles")
    check(changed.rows[0].shows.prefix(16).allSatisfy { films.prefix(16).contains($0) },
          "keep newly released titles at the front")
    let favorite = Show(id: "go", name: "Favourite", genres: ["Thriller"], credits: ["Director"])
    let match = Show(id: "new", name: "New", genres: ["Thriller"], credits: ["Director"])
    let progress = History(entry: Entry(show: favorite, ep: favorite.first), elapsed: 100, length: 120)
    let related = [Shelf(id: "matches", name: "Popular", shows: films + [favorite, match])]
    let personalized = HomeFeed(shelves: related, saved: [], history: [progress], ratings: ["f0": 1], seed: 2)
    check(personalized.current == match, "prioritize a genre and director from recent viewing")
    check((personalized.heroes + personalized.picks).allSatisfy { !["f0","go"].contains($0.id) },
          "keep disliked and in-progress titles out of recommendations")
    let saved = HomeFeed(shelves: [shelf, Shelf(id: "new", name: "New", shows: [match])],
                         saved: [favorite], history: [], seed: 2)
    check(saved.current == match && !saved.heroes.contains(favorite), "use My List without importing hidden titles")
    let liked = HomeFeed(shelves: related, saved: [], history: [], ratings: ["go": 5], seed: 2)
    check(liked.heroes.contains(match), "use high ratings in recommendations")
    let one = [Shelf(id: "one", name: "One", shows: [favorite])]
    var small = HomeFeed(shelves: one, saved: [], history: [progress])
    small.move(1)
    check(small.next == nil && small.current == favorite, "single seen item stays available without a timer")
    check(HomeFeed(shelves: one, saved: [], history: [], ratings: ["go": 2]).heroes.isEmpty,
          "a negative rating is respected even in a one-title catalogue")
    let family = Show(id: "family", name: "Family", genres: ["Family"])
    let kids = HomeFeed(shelves: TVKids.shelves(films: [family, favorite], series: []), saved: [favorite],
                        history: [progress], previous: home)
    check(kids.heroes == [family] && kids.picks.isEmpty, "only eligible Kids catalogue entries can be featured")
    let empty = HomeFeed(shelves: [], saved: films, history: [progress], previous: home)
    check(empty.current == nil && empty.picks.isEmpty && empty.rows.isEmpty, "empty catalogue cannot leak old picks")
    let stamp = Date(timeIntervalSince1970: 3000)
    var session = HomeSession()
    var created = 0
    func create(_ previous: HomeFeed) -> HomeFeed {
        created += 1
        return HomeFeed(shelves: rows, saved: [], history: [], previous: previous, seed: created)
    }
    var first = session.snapshot(revision: stamp, make: create)
    first.move(1)
    session.remember(first)
    _ = session.snapshot(revision: stamp, filter: "Films") { previous in
        HomeFeed(shelves: [shelf], saved: [], history: [], previous: previous)
    }
    let restored = session.snapshot(revision: stamp, make: create)
    check(created == 1 && first.current == restored.current && first.picks == restored.picks,
          "restoring Home keeps the visible hero and picks after navigation or filtering")
    check(first.rows.map(\.shows) == restored.rows.map(\.shows), "reopening Home keeps the same rows")
    check(HomeSession.remaining(since: stamp, now: stamp.addingTimeInterval(1799)) == 1,
          "leaving Home does not reset the 30-minute timer")
    check(HomeSession.remaining(since: stamp, now: stamp.addingTimeInterval(1801)) == 0,
          "an expired session requests fresh catalogues on return")
    let updated = session.snapshot(revision: stamp.addingTimeInterval(1801), make: create)
    check(created == 2 && updated.current != restored.current, "catalogue refresh replaces the old session")
    session = HomeSession()
    let switched = session.snapshot(revision: stamp) { _ in kids }
    check(switched.current == family, "a different TV profile never inherits the previous snapshot")
}
