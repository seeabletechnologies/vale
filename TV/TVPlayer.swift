import AVFoundation
import Combine
import SwiftUI
import TVVLCKit

struct TVTrack: Identifiable {
    let id: Int
    var title: String
    var language: String
    var forced = false
}

@MainActor final class TVPlayer: ObservableObject {
    let av = AVPlayer()
    private let seeker = PlaybackSeeker()
    private var trackCheck = 0.0
    let drawable = UIView()
    var vlc: VLCMediaPlayer?
    var relay: Relay?
    var torrent: TVTorrent?
    @Published var needsConsent = false
    func allowTorrent(remember: Bool) {
        if remember { library?.profile.torrentMode = .local }
        needsConsent = false
    }
    var audioGroup: AVMediaSelectionGroup?
    var subGroup: AVMediaSelectionGroup?
    var embedded: [TVTrack] = []
    var mkv: [Matroska.Subtitle] = []
    var extra: [Track] = []
    var cues: [Cue] = []
    var captionTask: Task<Void, Never>?
    var networkTasks = [Task<Void, Never>]()
    var endObserver: AnyCancellable?
    weak var library: TVLibrary?
    private var ownerID: String?
    var request: TVRequest?
    @Published var entry: Entry?
    @Published var status = "Finding a source…"
    @Published var failure: String?
    @Published var current = 0.0
    @Published var duration = 0.0
    @Published var playing = false
    @Published var ended = false
    @Published var usingVLC = false
    // Stays false until the picture is at the right position, so resuming does not flash the first frame.
    @Published var visible = false
    @Published var availableAudio = [AudioTrack]()
    @Published var subtitles = [TVTrack]()
    @Published var audioID = -1
    @Published var subtitleID = -1
    @Published var caption = ""
    @Published var prompt: EpisodePrompt?
    @Published var buffered = 0.0
    @Published var source: Stream?
    var timing = EpisodeTiming()
    var prompts = EpisodePrompts()
    var blocked = false
    // Set when a Top Shelf tile reopens the video that is already loaded.
    var resumes = false
    var stopped = false
    var manuallySelected = false
    var naturalEnd = false
    var started = false
    var resume = 0.0
    var lastSave = -10.0
    var trackSignature = ""
    var audioSignature = ""
    var audioRecovery = AudioRecovery()
    var next: Entry? { request?.trailer == false ? entry?.next : nil }
    var auto: Bool { library?.profile.autoplay == true && entry?.show.sample == false }
    var buffer: Double { Double(library?.profile.buffer ?? 15) * 60 }

    func start(_ ticket: TVRequest, library: TVLibrary) async {
        guard !stopped, !Task.isCancelled else { return }
        self.library = library
        ownerID = library.member.id
        library.player = self
        request = ticket
        var item = ticket.entry
        do {
            if !ticket.trailer && item.show.series && item.show.episodes.isEmpty {
                let show = await API.details(item.show, library.profile.addons)
                if let exact = show.episodes.first(where: { $0.id == item.id }) {
                    item = Entry(show: show, ep: exact)
                } else if item.ep.number == 0 {
                    guard !show.episodes.isEmpty else {
                        throw Problem("No episodes found. Check your metadata add-on.")
                    }
                    item = library.profile.preferred(show)
                }
            }
            try Task.checkCancellation()
            guard item.ep.available else { throw Problem("This episode hasn’t been released yet.") }
            entry = item
            let stream: Stream
            if let selected = ticket.source {
                stream = selected
            } else {
                stream = try await library.automatic(item)
            }
            try Task.checkCancellation()
            source = stream
            resume =
                ticket.trailer || (library.preview && !item.show.sample) ? 0 : library.profile.position(item.id)
            extra = stream.subs
            if !ticket.trailer {
                loadMetadata(item, profile: library.profile)
            }
            let cache: Relay?
            let url: URL
            let original: URL
            let route = library.profile.route
            if stream.torrent && route != .remote {
                guard route != .off else { throw Problem(library.profile.torrentHelp) }
                if route == .ask {
                    needsConsent = true
                    while needsConsent && !stopped { try await Task.sleep(for: .milliseconds(100)) }
                }
                try Task.checkCancellation()
                guard !stopped else { return }
                let reader = TVTorrent()
                torrent = reader
                status = "Finding torrent peers…"
                (cache, url) = try await reader.open(stream) { [weak self] text in self?.status = text }
                original = url
            } else {
                status = stream.torrent ? "Connecting to TorrServer…" : "Opening video…"
                original = try await TVServer.resolve(stream, server: library.profile.server)
                try Task.checkCancellation()
                let media = stream.torrent ? Stream(url: original.absoluteString, provider: "TorrServer") : stream
                (cache, url) = await Relay.start(original, source: media, cap: 3)
            }
            guard !Task.isCancelled, !stopped else {
                cache?.stop()
                return
            }
            relay = cache
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .moviePlayback)
            try? session.setActive(true)
            UIApplication.shared.isIdleTimerDisabled = true
            if ["mkv", "webm", "avi", "wmv", "ts", "m2ts", "mpeg", "mpg"].contains(
                original.pathExtension.lowercased())
                || cache?.mime.contains("matroska") == true
            {
                startVLC(url)
            } else {
                let video = AVPlayerItem(url: url)
                video.preferredForwardBufferDuration = PlaybackTuning.forwardBuffer(target: buffer, relayed: cache != nil)
                endObserver = NotificationCenter.default.publisher(
                    for: AVPlayerItem.didPlayToEndTimeNotification, object: video
                )
                .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.naturalEnd = true }
                av.appliesMediaSelectionCriteriaAutomatically = false
                av.replaceCurrentItem(with: video)
                networkTasks.append(Task { [weak self] in await self?.avTracks(video, url: url) })
                if resume > 0 { await av.seek(to: CMTime(seconds: resume, preferredTimescale: 600)) }
                try Task.checkCancellation()
                if !usingVLC && !stopped {
                    visible = true
                    av.play()
                }
            }
            var ticks = 0
            while !Task.isCancelled && !stopped && failure == nil {
                if let torrent, ticks % 4 == 0 {
                    let progress = try await torrent.progress()
                    if !started { status = progress }
                }
                try await tick(url)
                ticks += 1
                if !started && ticks > 170 { throw Problem("This source is not responding. Try another one.") }
                try await Task.sleep(for: .milliseconds(350))
            }
        } catch {
            if !Task.isCancelled && !stopped {
                failure = error.localizedDescription
                status = ""
                stop()
            }
        }
    }
    private func loadMetadata(_ item: Entry, profile: TVProfile) {
        timing = EpisodeTiming().including(item.ep)
        if profile.options.useIntroDB && item.show.series {
            networkTasks.append(
                Task { [weak self] in
                    if let times = await EpisodeTiming.lookup(item), !Task.isCancelled {
                        self?.timing = times.including(item.ep)
                    }
                })
        }
        if profile.captions {
            networkTasks.append(
                Task { [weak self] in
                    let list = await API.captions(item, profile.addons)
                    guard let self, !Task.isCancelled else { return }
                    self.extra = (self.extra + list).unique()
                    self.refreshTracks()
                })
        }
    }
    func startVLC(_ url: URL) {
        seeker.reset()
        av.pause()
        av.replaceCurrentItem(with: nil)
        endObserver = nil
        audioGroup = nil
        subGroup = nil
        availableAudio = []
        audioID = -1
        audioRecovery = AudioRecovery()
        embedded = []
        visible = false
        usingVLC = true
        let caching = relay == nil ? 2000 : 950
        let engine = VLCMediaPlayer(options: ["--sub-track=-1", "--network-caching=\(caching)"])
        engine.drawable = drawable
        engine.media = VLCMedia(url: url)
        vlc = engine
        engine.play()
        if let relay {
            networkTasks.append(
                Task { [weak self] in
                    if let data = try? await relay.store.read(0), !Task.isCancelled {
                        let tracks = await Task.detached(priority: .utility) { Matroska.subtitles(data) }.value
                        guard !Task.isCancelled else { return }
                        self?.mkv = tracks
                        self?.trackSignature = ""
                    }
                })
        }
    }
    private func tick(_ url: URL) async throws {
        if let vlc {
            if vlc.state == .error { throw Problem("The player couldn’t decode this stream.") }
            if let length = vlc.media?.length.intValue, length > 0, duration != Double(length) / 1000 {
                duration = Double(length) / 1000
            }
            playing = vlc.isPlaying
            current = seeker.observe(max(0, Double(vlc.time.intValue) / 1000))
            if playing && !visible && !seeker.moving && (resume == 0 || duration == 0) { visible = true }
            if playing && duration > 0 && resume > 0 {
                seek(resume)
                resume = 0
            }
            if vlc.state == .ended { naturalEnd = true }
            let now = ProcessInfo.processInfo.systemUptime
            if now >= trackCheck || trackSignature.isEmpty {
                refreshVLC(vlc)
                trackCheck = now + (started ? 2 : 0.4)
            }
        } else if let video = av.currentItem {
            if video.status == .failed {
                guard url.pathExtension.lowercased() != "m3u8" else {
                    throw Problem("Couldn’t open this HLS stream.")
                }
                resume = max(resume, current)
                startVLC(url)
                return
            }
            let length = video.duration.seconds
            if length.isFinite && duration != length { duration = max(0, length) }
            let time = av.currentTime().seconds
            if time.isFinite { current = seeker.observe(max(0, time)) }
            playing = av.timeControlStatus == .playing
        }
        if !naturalEnd && !seeker.moving { checkAudio(url) }
        if playing && (current > 0 || duration > 0) {
            if !status.isEmpty { status = "" }
            if !started { lastSave = current }
            started = true
        }
        if let relay, duration > 0, !naturalEnd {
            buffered = await relay.store.prefetch(time: current, duration: duration, seconds: buffer, seeking: seeker.moving)
        }
        guard !stopped && !Task.isCancelled else { return }
        if naturalEnd && !ended {
            ended = true
            playing = false
            status = ""
            current = duration
            record()
        }
        if started && !seeker.moving && !ended && abs(current - lastSave) >= 5 { record() }
        if !cues.isEmpty {
            let line = cues.first { $0.start <= current && current < $0.end }?.text ?? ""
            if line != caption { caption = line }
        }
        guard let library, started, request?.trailer == false, entry?.show.series == true else { return }
        let prefs = library.profile.options
        let action = prompts.update(
            timing: timing, time: current, duration: duration, hasNext: next != nil,
            autoplay: auto, countdown: prefs.countdown, playing: playing, ended: ended, blocked: blocked,
            now: ProcessInfo.processInfo.systemUptime)
        if playing && !blocked, let target = prompts.autoSkip(action, options: prefs) {
            seek(target)
        } else if action == .next(seconds: 0) {
            advance()
        } else if prompt != action {
            prompt = action
        }
    }
    func skip(_ delta: Double) {
        seek(current + delta, jump: true)
    }

    func seek(_ seconds: Double, jump: Bool = false) {
        let length = duration
        let writeTime: ((Int32) -> Void)? = vlc.map { engine in
            { millis in engine.time = VLCTime(int: millis) }
        }
        guard let goal = seeker.request(seconds, duration: length, jump: jump, av: av, vlc: writeTime) else { return }
        resume = 0
        audioRecovery.resetClock()
        prompts.resetClock()
        prompt = nil
        naturalEnd = false
        ended = false
        current = goal
        if let relay {
            Task { await relay.store.reposition(time: goal, duration: length) }
        }
    }
    func toggle() {
        if ended { seek(0) }
        if let vlc {
            if vlc.isPlaying { vlc.pause() } else { vlc.play() }
        } else if av.rate == 0 {
            av.play()
        } else {
            av.pause()
        }
    }
    func cancelNext() {
        prompts.cancel()
        prompt = nil
    }
    func advance() {
        guard let next, !stopped else { return }
        if case .next = prompt { ended = true }
        stop()
        library?.play(next)
    }
    func record() {
        guard let entry, let library, library.member.id == ownerID,
            !entry.show.id.hasPrefix("vale:magnet:"), request?.trailer == false,
            current > 0 || ended
        else { return }
        library.profile.record(entry, at: ended ? duration : current, total: duration)
        lastSave = current
    }
    func stop() {
        guard !stopped else { return }
        stopped = true
        seeker.reset()
        record()
        library?.sync()
        networkTasks.forEach { $0.cancel() }
        captionTask?.cancel()
        endObserver = nil
        av.pause()
        av.replaceCurrentItem(with: nil)
        vlc?.stop()
        vlc?.drawable = nil
        relay?.stop()
        if let torrent {
            self.torrent = nil
            Task { await torrent.close() }
        }
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
