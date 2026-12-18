import Foundation

func checkEpisodeControls() throws {
    var series = Show.tide
    series.id = "tt14688458"
    let entry = Entry(show: series, ep: series.first)
    let defaults = EpisodeOptions()
    check(!defaults.skipIntro && !defaults.skipRecap && defaults.countdown == 5, "manual skips and a five second countdown by default")
    check(EpisodeTiming.url(for: entry)?.absoluteString ==
          "https://api.introdb.app/segments?imdb_id=tt14688458&season=1&episode=1", "send only the title ID and episode numbers")
    check(EpisodeTiming.url(for: Entry(show: .tide, ep: Show.tide.first)) == nil, "no external lookup for samples")
    let movie = Show(id: "tt1160419", name: "Dune")
    let film = Entry(show: movie, ep: movie.first)
    check(EpisodeTiming.url(for: film) == nil, "no episode lookup for films")
    check(History(entry: film, elapsed: 31, length: 630).tileDetail == "10 min left", "film tile shows remaining time")
    check(History(entry: entry, elapsed: 1, length: 600).tileDetail == "S1 E1 · The Return", "episode tile includes number and title")
    check(Episode(id: "a", name: "Episode 7", season: 2, number: 7).tileLabel == "S2 E7", "no repeated episode numbers")
    let payload: JSON = [
        "imdb_id": series.id, "season": 1, "episode": 1,
        "recap": ["start_ms": 1000, "end_ms": 51000, "confidence": 1],
        "intro": ["start_sec": 272, "end_sec": 363, "confidence": 1],
        "outro": ["start_sec": 3503, "end_sec": 3563.39, "confidence": 1]
    ]
    let timing = EpisodeTiming.parse(payload, for: entry)!
    check(EpisodeTiming.parse(payload, for: entry.next!) == nil, "reject another episode’s timings")
    let saved = try JSONEncoder().encode(timing)
    let restored = try JSONDecoder().decode(EpisodeTiming.self, from: saved)
    check(restored == timing, "offline timing round trip")
    check(EpisodeTiming.Segment(1,0) == nil && EpisodeTiming.Segment(-1,10) == nil &&
          EpisodeTiming.Segment(0,.infinity) == nil, "reject invalid times")
    let options = EpisodeOptions(skipIntro: true, skipRecap: true)
    var state = EpisodePrompts()
    func step(_ time: Double, _ now: Double = 1, markers: EpisodeTiming = timing, hasNext: Bool = true,
              autoplay: Bool = true, playing: Bool = true, ended: Bool = false, blocked: Bool = false,
              duration: Double = 3563.39, countdown: Int = 5) -> EpisodePrompt? {
        state.update(timing: markers, time: time, duration: duration, hasNext: hasNext,
                     autoplay: autoplay, countdown: countdown, playing: playing, ended: ended, blocked: blocked, now: now)
    }
    check(step(0) == nil && step(1) == .skip(.recap, 51), "recap appears only in its window")
    let recap = step(12)
    check(state.autoSkip(recap, options: defaults) == nil && state.autoSkip(recap, options: options) == 51, "auto recap is opt in")
    check(step(51) == nil && step(271.9) == nil, "keep the cold open before the intro")
    let intro = step(272)
    check(intro == .skip(.intro, 363) && step(363) == nil, "skip intro appears and disappears at boundaries")
    check(state.autoSkip(intro, options: options) == 363 && state.autoSkip(intro, options: options) == nil,
          "seeking back into an intro does not cause a skip loop")
    state = EpisodePrompts()
    var legacy = entry.ep
    legacy.introEnd = 50
    let legacyPrompt = step(0, markers: EpisodeTiming().including(legacy))
    check(legacyPrompt == .skip(.intro, 50) && state.autoSkip(legacyPrompt, options: options) == nil,
          "end-only add-on markers remain manual")
    check(step(310, hasNext: false, duration: 350) == nil, "do not seek beyond the recording")
    check(step(3502.9) == nil && step(3503, hasNext: false) == nil, "no early credits or phantom next episode")
    check(step(3503, autoplay: false) == .next(seconds: nil), "next remains available with autoplay off")
    check(step(3503, 10) == .next(seconds: 5) && step(3504, 11) == .next(seconds: 4), "count down at verified credits")
    check(step(3504, 15, playing: false) == .next(seconds: 4) && step(3504, 20, blocked: true) == .next(seconds: 4),
          "pause countdown for paused playback and player menus")
    check(step(3505, 21) == .next(seconds: 4), "resume without charging paused time")
    state.cancel()
    check(step(3506, 22) == nil && step(3563, 80, ended: true) == nil, "Watch Credits also cancels autoplay at end")
    state = EpisodePrompts()
    let none = EpisodeTiming()
    check(step(3503, markers: none) == nil && step(3504, markers: none) == .next(seconds: nil),
          "offer manual Next Episode during the last minute without markers")
    check(step(3563, 1, markers: none, playing: false, ended: true) == .next(seconds: 5), "wait for the actual ending when timing is missing")
    for i in 2...5 { _ = step(3563, Double(i), markers: none, playing: false, ended: true) }
    check(step(3563, 6, markers: none, playing: false, ended: true) == .next(seconds: 0), "advance after five seconds")
    state.resetClock()
    check(step(3503, 8, countdown: 10) == .next(seconds: 10), "respect custom countdown")
    let post = EpisodeTiming(credits: EpisodeTiming.Segment(3400, 3450))
    check(step(3405, 9, markers: post) == .next(seconds: nil), "preserve scenes after the credits")
    var withScene = payload
    withScene["post_credits"] = ["start_sec": 3555, "end_sec": 3562]
    let withStinger = EpisodeTiming.parse(withScene, for: entry)!
    check(step(3504, 10, markers: withStinger) == .next(seconds: nil), "respect explicit post-credit scenes even near the end")
    let uncertain = EpisodeTiming(credits: EpisodeTiming.Segment(3400, 3563, automatic: false))
    check(step(3420, 10, markers: uncertain) == .next(seconds: nil), "no early autoplay on uncertain credits")
    series.episodes = [entry.ep, Episode(id: "special", name: "Bonus", season: 0, number: 1)]
    check(Entry(show: series, ep: entry.ep).next == nil, "do not jump from a finale to a special")
    series.episodes[1] = Episode(id: "future", name: "Next", season: 2, number: 1, release: "2999-01-01")
    check(Entry(show: series, ep: entry.ep).next == nil, "no autoplay for unreleased episodes")
}
