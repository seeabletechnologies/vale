import Foundation

struct EpisodeOptions: Codable {
    var useIntroDB = true
    var skipIntro = false
    var skipRecap = false
    var countdown = 5
}

struct EpisodeTiming: Codable, Equatable {
    struct Segment: Codable, Equatable {
        let start: Double
        let end: Double
        let automatic: Bool

        init?(_ start: Double?, _ end: Double?, automatic: Bool = true) {
            guard let start, let end, start.isFinite, end.isFinite, start >= 0, end > start else { return nil }
            self.start = start
            self.end = end
            self.automatic = automatic
        }

        func contains(_ time: Double, duration: Double) -> Bool {
            start <= time && time < end && end < duration
        }
    }

    var intro: Segment?
    var recap: Segment?
    var credits: Segment?

    static func url(for entry: Entry) -> URL? {
        let id = entry.show.id
        guard entry.show.series, entry.ep.season > 0, entry.ep.number > 0,
              id.range(of: #"^tt[0-9]{7,8}$"#, options: .regularExpression) != nil else { return nil }
        var url = URLComponents(string: "https://api.introdb.app/segments")
        url?.queryItems = [
            URLQueryItem(name: "imdb_id", value: id),
            URLQueryItem(name: "season", value: String(entry.ep.season)),
            URLQueryItem(name: "episode", value: String(entry.ep.number))
        ]
        return url?.url
    }

    static func parse(_ data: JSON, for entry: Entry) -> Self? {
        guard data.str("imdb_id") == entry.show.id,
              Int(data.str("season")) == entry.ep.season, Int(data.str("episode")) == entry.ep.number
        else { return nil }
        func read(_ key: String) -> Segment? {
            let obj = data.obj(key)
            func seconds(_ side: String) -> Double? {
                Double(obj.str(side + "_sec")) ?? Double(obj.str(side + "_ms")).map { $0 / 1000 }
            }
            let followedByScene = key == "outro" && !data.obj("post_credits").isEmpty
            let confident = (Double(obj.str("confidence")) ?? 0) >= 0.7
            return Segment(seconds("start"), seconds("end"), automatic: confident && !followedByScene)
        }
        let result = Self(intro: read("intro"), recap: read("recap"), credits: read("outro"))
        return result == Self() ? nil : result
    }

    static func lookup(_ entry: Entry) async -> Self? {
        guard let url = url(for: entry), !Task.isCancelled,
              let data = try? await API.fetch(url), !Task.isCancelled else { return nil }
        return parse(data, for: entry)
    }

    // Prefer timings supplied for the specific cut. Old end-only markers are manual.
    func including(_ ep: Episode) -> Self {
        let recap = Segment(ep.recapStart, ep.recapEnd) ?? self.recap
            ?? Segment(0, ep.recapEnd, automatic: false)
        let intro = Segment(ep.introStart, ep.introEnd) ?? self.intro
            ?? Segment(recap?.end ?? 0, ep.introEnd, automatic: false)
        return Self(intro: intro, recap: recap, credits: credits)
    }
}

enum SkipKind: String, Hashable {
    case recap = "Skip Recap"
    case intro = "Skip Intro"
}

enum EpisodePrompt: Equatable {
    case skip(SkipKind, Double)
    case next(seconds: Int?)
}

// The clock runs only during playback or after a natural end. A paused player,
// an open sheet or a stall must never consume the viewer's chance to cancel.
struct EpisodePrompts {
    private var handled = Set<SkipKind>()
    private(set) var cancelled = false
    private var lastTick: TimeInterval?
    private var elapsed = 0.0

    mutating func cancel() {
        cancelled = true
        resetClock()
    }

    mutating func resetClock() {
        elapsed = 0
        lastTick = nil
    }

    mutating func autoSkip(_ prompt: EpisodePrompt?, options: EpisodeOptions) -> Double? {
        guard case let .skip(kind, end) = prompt,
              (kind == .intro ? options.skipIntro : options.skipRecap),
              handled.insert(kind).inserted else { return nil }
        return end
    }

    mutating func update(
        timing: EpisodeTiming, time: Double, duration: Double, hasNext: Bool,
        autoplay: Bool, countdown: Int, playing: Bool, ended: Bool, blocked: Bool, now: TimeInterval
    ) -> EpisodePrompt? {
        guard duration.isFinite, duration > 0, time.isFinite, time >= 0 else { resetClock(); return nil }
        if !ended {
            for (kind, segment) in [(SkipKind.recap, timing.recap), (.intro, timing.intro)] {
                if let segment, segment.contains(time, duration: duration) {
                    resetClock()
                    if !segment.automatic { handled.insert(kind) }
                    return .skip(kind, segment.end)
                }
            }
        }
        guard hasNext, !cancelled else { resetClock(); return nil }
        let credits = timing.credits.flatMap { segment -> EpisodeTiming.Segment? in
            guard segment.start >= duration * 0.65, segment.start < duration,
                  segment.end <= duration + 30 else { return nil }
            return segment
        }
        let offer = credits?.start ?? max(duration - 60, duration * 0.8)
        guard ended || time >= offer else { resetClock(); return nil }

        // Keep the fallback manual until the video ends. Don't cut off a scene after credits.
        let timed = credits.map { $0.automatic && abs($0.end - duration) <= 12 } ?? false
        guard autoplay && (ended || timed) else { resetClock(); return .next(seconds: nil) }
        if !blocked && (playing || ended) {
            if let lastTick { elapsed += min(1, max(0, now - lastTick)) }
            lastTick = now
        } else {
            lastTick = nil
        }
        return .next(seconds: max(0, min(15, max(3, countdown)) - Int(elapsed)))
    }
}
