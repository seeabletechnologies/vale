import AVFoundation
import AVKit
import Combine
import MobileVLCKit
import SwiftUI

struct PreparedStream {
    let source: Stream
    let original: URL
    let proxy: Relay
    let local: URL
}

struct Selection: Identifiable {
    var id: Int
    var name: String
    var lang: String
    var forced = false
}
@MainActor final class Player: ObservableObject {
    let av = AVPlayer()
    private let seeker = PlaybackSeeker()
    private var trackCheck = 0.0
    let layer = AVPlayerLayer()
    let surface = UIView()
    var vlc: VLCMediaPlayer?
    var pip: AVPictureInPictureController?
    var relay: Relay?
    var source: Stream?
    weak var app: Store?
    var entry: Entry?
    var avAudio: AVMediaSelectionGroup?
    var avSubs: AVMediaSelectionGroup?
    var extras = [Track]()
    var offline = [OfflineCaption]()
    var cues = [Cue]()
    var task: Task<Void, Never>?
    var captionTask: Task<Void, Never>?
    private var nextTask: Task<Void, Never>?
    private var timingTask: Task<Void, Never>?
    private var timing = EpisodeTiming()
    private var prompts = EpisodePrompts()
    var controlsBlocked = false
    @Published private(set) var prompt: EpisodePrompt?
    var nextEpisode: Entry? {
        guard let app, let entry, entry.show.series, source?.provider != "Trailer",
              let next = entry.next, app.online || entry.show.sample || app.downloaded(next) != nil
        else { return nil }
        return next
    }
    private var prepared: PreparedStream?
    var resume = 0.0
    var waiting = 0
    var goal = 0.0
    var didStart = false
    var stopped = false
    var fallback = false
    var lastMark = -10.0
    private var audioRecovery = AudioRecovery()
    private var vlcAudioSignature = [String]()
    private var vlcSubtitleSignature = [String]()
    var mkv = [Matroska.Subtitle]()

    var startupTicks = 0
    var lastPosition = 0.0
    var lastAdvancing = Date()
    private var endObserver: AnyCancellable?
    private var avReachedEnd = false
    var hasEnded = false
    @Published var current = 0.0
    @Published var total = 0.0
    @Published var cachedBytes: Int64 = 0
    @Published var streamRate = 0.0
    @Published var buffered = 0.0
    @Published var message: String?
    @Published var status = "Finding a source…"
    @Published var playing = false
    @Published var useVLC = false
    @Published var speed: Float = 1
    @Published var audio = [AudioTrack]()
    @Published var captions = [Selection]()
    @Published var selectedAudio = -1
    @Published var selectedSub = -1
    @Published var caption = ""
    @Published var offset = 0.0
    @Published var mode = ""
    @Published var savedCache = false
    @Published var saving = false
    @Published var exportProgress = 0.0
    @Published private(set) var videoSize: CGSize = .zero
    var manual = false
    func start(_ item: Playback, app: Store) async {
        self.app = app
        entry = item.entry
        let e = item.entry
        mode = app.prefs.overrides[e.show.id] ?? app.prefs.mode
        resume = app.watching.first { $0.id == e.id }?.elapsed ?? 0
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        do {
            let stream: Stream
            if let input = item.stream { stream = input } else { stream = try await app.automatic(e) }
            source = stream
            try Task.checkCancellation()
            if stream.provider != "Trailer", e.show.series {
                timing = EpisodeTiming().including(e.ep)
                if app.prefs.episodeOptions.useIntroDB {
                    if let saved = app.downloaded(e)?.timing {
                        timing = saved.including(e.ep)
                    } else {
                        timingTask = Task { [weak self] in
                            guard let found = await EpisodeTiming.lookup(e), !Task.isCancelled,
                                  let self, !self.stopped else { return }
                            self.timing = found.including(e.ep)
                            app.transfers.change(e.id) { $0.timing = found }
                        }
                    }
                }
            }
            if stream.torrent && !app.prefs.peerAllowed {
                throw Problem("Enable peer-to-peer playback under Library → Playback to use this magnet.")
            }
            status = stream.torrent ? "Connecting to peers…" : "Opening video…"
            let original: URL
            let url: URL
            let proxy: Relay?
            if let prior = item.prepared {
                original = prior.original
                url = prior.local
                proxy = prior.proxy
            } else {
                original = try await Torrent.shared.resolve(stream)
                try Task.checkCancellation()
                (proxy, url) = await Relay.start(original, source: stream, cap: app.prefs.cacheGB)
            }
            guard !Task.isCancelled && !stopped else {
                proxy?.stop()
                return
            }
            relay = proxy
            if original.isFileURL { offline = Disk.get(e.id.digest + ".captions", [OfflineCaption]()) }
            extras = (offline.map(\.track) + stream.subs).unique()
            if ["mkv", "webm", "avi", "flv", "wmv", "m2ts"].contains(original.pathExtension.lowercased())
                || proxy?.mime.contains("matroska") == true
            {
                startVLC(url)
                Task {
                    if let proxy, let data = try? await proxy.store.read(0) {
                        mkv = await Task.detached(priority: .utility) { Matroska.subtitles(data) }.value
                    } else if original.isFileURL {
                        mkv = await Matroska.read(original)
                    }
                    if !stopped { setOptions() }
                }
            } else {
                let item = AVPlayerItem(url: url)
                item.preferredForwardBufferDuration = nativeBuffer
                av.appliesMediaSelectionCriteriaAutomatically = false
                endObserver = NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.avReachedEnd = true }
                av.replaceCurrentItem(with: item)
                layer.player = av
                if AVPictureInPictureController.isPictureInPictureSupported() {
                    pip = AVPictureInPictureController(playerLayer: layer)
                }
                if resume > 0 { await av.seek(to: CMTime(seconds: resume, preferredTimescale: 600)) }
                if proxy != nil { waiting = app.prefs.minBuffer }
                if waiting == 0 && !stopped {
                    av.play()
                    if speed != 1 { av.rate = speed }
                }
                task = Task { [weak self] in await self?.loadAV(item, url: url) }
            }
            app.smart(e)
            if app.prefs.findSubs && !original.isFileURL {
                Task { [weak self] in
                    let tracks = await API.captions(e, app.prefs.addons)
                    guard let self, !self.stopped else { return }
                    self.extras = (self.extras + tracks).unique()
                    self.setOptions()
                }
            }
            while !Task.isCancelled && !stopped && message == nil {
                await tick(url)
                try await Task.sleep(for: .milliseconds(400))
            }
        } catch { if !Task.isCancelled && !stopped { message = error.localizedDescription } }
    }
    private var nativeBuffer: Double {
        PlaybackTuning.forwardBuffer(target: bufferDuration, relayed: relay != nil)
    }
    var bufferDuration: Double {
        guard let m = app?.minutes else { return 900 }
        return m == 181 ? 86400 : Double(m * 60)
    }
    func loadAV(_ item: AVPlayerItem, url: URL) async {
        let group = try? await item.asset.loadMediaSelectionGroup(for: .audible)
        guard !Task.isCancelled, !stopped, !useVLC, item === av.currentItem else { return }
        avAudio = group
        if let group, !group.options.isEmpty {
            audio = group.options.enumerated().map { i, option in
                let codecs = option.mediaSubTypes.map { value in
                    let code = withUnsafeBytes(of: value.uint32Value.bigEndian) { String(decoding: $0, as: UTF8.self) }
                    return AudioTrack.format(code)
                }
                return AudioTrack(
                    id: i, name: option.displayName, lang: option.extendedLanguageTag ?? option.displayName,
                    codec: codecs.first { !$0.isEmpty } ?? "", playable: option.isPlayable,
                    auxiliary: option.hasMediaCharacteristic(.describesVideoForAccessibility)
                        || option.hasMediaCharacteristic(.isAuxiliaryContent))
            }
            if !audio.isEmpty && !audio.contains(where: \.playable) && canRetryWithVLC(url) {
                retryWithVLC(url)
                return
            }
            chooseAudio(current: avSelection(item, group: group))
        } else {
            // Many MP4s leave their audio tracks ungrouped, so there is no list to choose from.
            let silent = await hasOnlyUnsupportedAudio(item.asset)
            guard !Task.isCancelled, !stopped, !useVLC, item === av.currentItem else { return }
            if silent && canRetryWithVLC(url) {
                retryWithVLC(url)
                return
            }
        }
        let subs = try? await item.asset.loadMediaSelectionGroup(for: .legible)
        guard !Task.isCancelled, !stopped, !useVLC, item === av.currentItem else { return }
        avSubs = subs
        setOptions()
    }

    /// False for a video with no audio at all, or if its tracks cannot be read.
    private func hasOnlyUnsupportedAudio(_ asset: AVAsset) async -> Bool {
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else { return false }
        for track in tracks {
            guard let (enabled, playable) = try? await track.load(.isEnabled, .isPlayable) else { return false }
            if enabled && playable { return false }
        }
        return true
    }

    private func avSelection(_ item: AVPlayerItem, group: AVMediaSelectionGroup) -> Int {
        guard let active = item.currentMediaSelection.selectedMediaOption(in: group) else { return -1 }
        return group.options.firstIndex(of: active) ?? -1
    }

    private func canRetryWithVLC(_ url: URL) -> Bool {
        !fallback && !["m3u8", "m3u", "mpd"].contains(url.pathExtension.lowercased())
    }

    private func retryWithVLC(_ url: URL) {
        fallback = true
        resume = max(resume, current)
        startVLC(url)
    }

    func startVLC(_ url: URL) {
        seeker.reset()
        endObserver = nil
        av.pause()
        av.replaceCurrentItem(with: nil)
        task?.cancel()
        avAudio = nil
        avSubs = nil
        pip = nil
        selectedSub = -1
        selectedAudio = -1
        audioRecovery = AudioRecovery()
        audio = []
        captions = []
        waiting = 0
        let caching = relay == nil ? 1800 : 950
        let player = VLCMediaPlayer(options: ["--sub-track=-1", "--network-caching=\(caching)"])
        vlc = player
        player.drawable = surface
        player.media = VLCMedia(url: url)
        useVLC = true
        player.play()
    }
    func vlcList(_ names: [Any]?, _ indexes: [Any]?) -> [Selection] {
        zip(names ?? [], indexes ?? []).compactMap { name, index -> Selection? in
            guard let s = name as? String, let i = index as? NSNumber, i.intValue >= 0 else { return nil }
            let lang =
                languages.keys.first { key in
                    s.lowercased().contains(languages[key]!.lowercased())
                        || s.lowercased().split(whereSeparator: { !$0.isLetter }).contains {
                            SubtitlePolicy.matches(String($0), key)
                        }
                } ?? ""
            return Selection(id: i.intValue, name: s, lang: lang, forced: SubtitlePolicy.forced(s))
        }
    }
    func setOptions() {
        var list = [Selection]()
        if let vlc {
            list = vlcList(vlc.videoSubTitlesNames, vlc.videoSubTitlesIndexes)
            if list.count == mkv.count {
                for i in list.indices {
                    list[i].forced = list[i].forced || mkv[i].forced || SubtitlePolicy.forced(mkv[i].name)
                    if list[i].lang.isEmpty { list[i].lang = mkv[i].language }
                    if !mkv[i].name.isEmpty { list[i].name = mkv[i].name }
                }
            }
        } else {
            list = (avSubs?.options ?? []).enumerated().map { i, option in
                Selection(
                    id: i, name: option.displayName, lang: option.extendedLanguageTag ?? option.displayName,
                    forced: option.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
                        || SubtitlePolicy.forced(option.displayName))
            }
        }
        list += extras.enumerated().map { i, t in
            Selection(id: 100000 + i, name: t.name, lang: t.lang, forced: t.forced)
        }
        captions = list
        if !manual { applyPolicy() }
    }
    private func vlcTracks(_ player: VLCMediaPlayer) -> [AudioTrack] {
        let tracks = vlcList(player.audioTrackNames, player.audioTrackIndexes)
        let metadata = (player.media?.tracksInformation as? [JSON] ?? []).filter {
            $0.str(VLCMediaTracksInformationType) == VLCMediaTracksInformationTypeAudio
        }
        return tracks.map { track in
            let info = metadata.first {
                ($0[VLCMediaTracksInformationId] as? NSNumber)?.intValue == track.id
            } ?? [:]
            let language = info.str(VLCMediaTracksInformationLanguage)
            let code = (info[VLCMediaTracksInformationCodec] as? NSNumber)?.uint32Value ?? 0
            let fourCC = withUnsafeBytes(of: code.littleEndian) { String(decoding: $0, as: UTF8.self) }
            let description = info.str(VLCMediaTracksInformationDescription)
            let name = description.isEmpty || track.name.localizedCaseInsensitiveContains(description)
                ? track.name : track.name + " • " + description
            return AudioTrack(
                id: track.id, name: name, lang: language == "und" ? track.lang : language.or(track.lang),
                codec: AudioTrack.format(fourCC),
                channels: (info[VLCMediaTracksInformationAudioChannelsNumber] as? NSNumber)?.intValue ?? 0)
        }
    }

    private func chooseAudio(current: Int) {
        guard let id = audioRecovery.choice(audio, preferred: app?.prefs.audio ?? "en", current: current) else {
            return
        }
        if id != selectedAudio { selectAudio(id, automatic: true) }
    }

    func selectAudio(_ i: Int, automatic: Bool = false) {
        guard audio.contains(where: { $0.id == i && $0.playable }) else { return }
        audioRecovery.selected(i, manually: !automatic)
        selectedAudio = i
        if let vlc {
            if vlc.currentAudioTrackIndex != Int32(i) { vlc.currentAudioTrackIndex = Int32(i) }
        } else if let group = avAudio, group.options.indices.contains(i) {
            if let item = av.currentItem, avSelection(item, group: group) != i {
                item.select(group.options[i], in: group)
            }
        }
        if !manual { applyPolicy() }
    }

    private func checkAudio(_ url: URL) {
        guard audioRecovery.checking, selectedAudio >= 0, !hasEnded else { return }
        let evidence: AudioRecovery.Evidence
        var pictures: Int32 = 0
        if let vlc, let stats = vlc.media?.statistics {
            pictures = stats.displayedPictures
            if vlc.currentAudioTrackIndex != Int32(selectedAudio) {
                evidence = .selection(false)
            } else if stats.decodedVideo > 0 || pictures > 0 {
                evidence = .buffers(stats.playedAudioBuffers)
            } else {
                evidence = .unknown
            }
        } else if let item = av.currentItem, let group = avAudio, item.status == .readyToPlay {
            evidence = .selection(avSelection(item, group: group) == selectedAudio
                && group.options.indices.contains(selectedAudio) && group.options[selectedAudio].isPlayable)
        } else { return }
        guard audioRecovery.rejected(selectedAudio, time: current, playing: playing, evidence: evidence, pictures: pictures) else {
            return
        }
        let previous = selectedAudio
        chooseAudio(current: previous)
        if previous != selectedAudio, let vlc, vlc.isSeekable {
            // A dead audio clock can leave the demuxer far ahead of the picture.
            // Refill the newly selected track at the actual playback position.
            vlc.time = VLCTime(int: Int32(clamping: Int(current * 1000)))
        } else if previous == selectedAudio && !useVLC && canRetryWithVLC(url) {
            retryWithVLC(url)
        }
    }

    func applyPolicy() {
        let language = app?.prefs.language ?? "en"
        let spoken = audio.first { $0.id == selectedAudio }?.lang ?? ""
        let chosen = SubtitlePolicy.choose(
            mode: mode, language: language, audio: spoken, tracks: captions.map { ($0.lang, $0.forced) })
        selectSub(chosen.map { captions[$0].id } ?? -1, automatic: true)
    }
    func selectSub(_ i: Int, automatic: Bool = false) {
        manual = !automatic
        if i >= 100000 && selectedSub == i && (captionTask != nil || !cues.isEmpty) { return }
        if selectedSub != i { selectedSub = i }
        captionTask?.cancel()
        captionTask = nil
        cues = []
        caption = ""
        if let vlc {
            let index: Int32 = (0..<100000).contains(i) ? Int32(i) : -1
            if vlc.currentVideoSubTitleIndex != index { vlc.currentVideoSubTitleIndex = index }
        } else if let group = avSubs {
            let option = group.options.indices.contains(i) ? group.options[i] : nil
            if let item = av.currentItem, item.currentMediaSelection.selectedMediaOption(in: group) != option {
                item.select(option, in: group)
            }
        }
        guard i >= 100000, extras.indices.contains(i - 100000) else { return }
        let t = extras[i - 100000]
        if let saved = offline.first(where: { $0.track == t }) {
            cues = saved.cues
            return
        }
        captionTask = Task {
            defer { if !Task.isCancelled { captionTask = nil } }
            guard let url = t.url.web, let (data, _) = try? await API.session.data(from: url),
                data.count < 5_000_000, !Task.isCancelled
            else { return }
            let parsed = await Task.detached(priority: .utility) { Cue.parse(data) }.value
            guard !Task.isCancelled, !stopped else { return }
            cues = parsed
        }
    }
    func tick(_ url: URL) async {
        guard let app, let entry else { return }
        // Track resolution changes, including a switch from AVPlayer to VLC.
        let size = vlc?.videoSize ?? av.currentItem?.presentationSize ?? .zero
        if size != videoSize { videoSize = size }
        var end = false
        if let vlc {
            let length = Double(vlc.media?.length.intValue ?? 0) / 1000
            if length > 0 && total != length { total = length }
            if resume > 0 && total > 0 && vlc.isPlaying {
                seek(resume)
                resume = 0
            }
            current = seeker.observe(max(0, Double(vlc.time.intValue) / 1000))
            playing = vlc.isPlaying
            if vlc.state == .error { message = "This video could not be decoded. Try another source." }
            end = vlc.state == .ended
            let now = ProcessInfo.processInfo.systemUptime
            if now >= trackCheck {
                trackCheck = now + (didStart ? 2 : 0.4)
                let signature = [String(describing: vlc.audioTrackIndexes), String(describing: vlc.audioTrackNames)]
                if signature != vlcAudioSignature {
                    vlcAudioSignature = signature
                    audio = vlcTracks(vlc)
                    chooseAudio(current: Int(vlc.currentAudioTrackIndex))
                }
                let subtitles = [String(describing: vlc.videoSubTitlesIndexes), String(describing: vlc.videoSubTitlesNames)]
                if subtitles != vlcSubtitleSignature {
                    vlcSubtitleSignature = subtitles
                    setOptions()
                }
            }
        } else if let item = av.currentItem {
            if item.status == .failed {
                if canRetryWithVLC(url) {
                    retryWithVLC(url)
                    return
                }
                message = item.error?.localizedDescription ?? "Playback failed."
                return
            }
            let duration = item.duration.seconds
            if duration.isFinite && total != duration { total = max(0, duration) }
            let t = av.currentTime().seconds
            if t.isFinite { current = seeker.observe(max(0, t)) }
            playing = av.timeControlStatus == .playing
            buffered =
                item.loadedTimeRanges.map { $0.timeRangeValue }.filter { $0.start.seconds <= current + 0.5 }.map {
                    $0.end.seconds - current
                }.filter { $0.isFinite && $0 >= 0 }.max() ?? 0
            if item.preferredForwardBufferDuration != nativeBuffer {
                item.preferredForwardBufferDuration = nativeBuffer
            }
            end = avReachedEnd
        }
        if !end && !seeker.moving { checkAudio(url) }
        if let proxy = relay, total > 0 {
            (cachedBytes, streamRate) = await proxy.store.statistics()
            let ahead = await proxy.store.prefetch(time: current, duration: total, seconds: bufferDuration, seeking: seeker.moving)
            buffered = max(useVLC ? 0 : buffered, ahead)
            if waiting > 0 {
                if buffered >= min(Double(waiting), max(0, total - current - 0.5)) {
                    waiting = 0
                    av.playImmediately(atRate: speed)
                } else {
                    status = "Buffering \(Int(buffered)) of \(waiting) seconds…"
                }
            }
        }
        if playing && (current > 0 || total > 0) {
            if !status.isEmpty { status = "" }
            if !didStart { lastMark = current }
            didStart = true
        }
        if total == 0 && current == 0 && !didStart {
            startupTicks += 1
            if startupTicks > 120 {
                message = "This source did not start. Try another stream or check the connection."
            }
        }
        if current > 0 && current != lastPosition {
            lastAdvancing = Date()
            lastPosition = current
        }
        if didStart && !playing && !useVLC && av.timeControlStatus == .waitingToPlayAtSpecifiedRate
            && Date().timeIntervalSince(lastAdvancing) > 3
        {
            status = "Reconnecting…"
        }
        if !playing && !didStart && waiting == 0 && av.timeControlStatus == .paused && !useVLC && total > 0
            && !hasEnded
        {
            status = ""
        }
        guard !stopped && !Task.isCancelled else { return }
        if didStart && !seeker.moving && !hasEnded && abs(current - lastMark) >= 4 && source?.provider != "Trailer" {
            app.mark(entry, time: current, total: total)
            lastMark = current
        }
        if !cues.isEmpty {
            let t = current - offset
            let line = cues.first { $0.start <= t && t < $0.end }?.text ?? ""
            if line != caption { caption = line }
        }
        if total > 0 && current > total * 0.8 && total - current < 120 && playing && app.prefs.travel
            && app.prefs.autoNext && !prompts.cancelled && !entry.show.sample && nextTask == nil, let next = nextEpisode,
            app.downloaded(next) == nil
        {
            warm(next, app: app)
        }
        if end && !hasEnded {
            hasEnded = true
            status = ""
            playing = false
            didStart = false
            if source?.provider != "Trailer" {
                app.mark(entry, time: total, total: total)
                if app.prefs.removeWatched, entry.show.series, let d = app.downloaded(entry) { app.transfers.remove(d) }
            }
        }
        guard entry.show.series, source?.provider != "Trailer", message == nil, didStart || hasEnded else { return }
        let options = app.prefs.episodeOptions
        let next = nextEpisode
        let action = prompts.update(
            timing: timing, time: current, duration: total, hasNext: next != nil,
            autoplay: app.prefs.autoNext && !entry.show.sample, countdown: options.countdown,
            playing: playing, ended: hasEnded, blocked: controlsBlocked, now: ProcessInfo.processInfo.systemUptime)
        if playing && !controlsBlocked, let target = prompts.autoSkip(action, options: options) {
            seek(target)
        } else if action == .next(seconds: 0), let next {
            advance(next)
        } else if prompt != action {
            prompt = action
        }
    }

    func watchCredits() {
        prompts.cancel()
        prompt = nil
        nextTask?.cancel()
        prepared?.proxy.stop()
        prepared = nil
    }
    // Once the current episode is nearly complete keep a small head start for autoplay.
    func warm(_ next: Entry, app: Store) {
        nextTask = Task {
            do {
                let stream = try await app.automatic(next)
                try Task.checkCancellation()
                guard !stopped, app.prefs.travel else { return }
                let original = try await Torrent.shared.resolve(stream)
                let (proxy, local) = await Relay.start(original, source: stream, cap: app.prefs.cacheGB)
                guard let proxy else { return }
                if stopped || Task.isCancelled || !app.prefs.travel {
                    proxy.stop()
                    return
                }
                prepared = PreparedStream(source: stream, original: original, proxy: proxy, local: local)
                for offset in stride(from: 0, to: min(12 * 1024 * 1024, proxy.count), by: Blocks.unit) {
                    try Task.checkCancellation()
                    if !app.prefs.travel { return }
                    _ = try await proxy.store.read(offset)
                }
            } catch { return }
        }
    }
    func advance(_ next: Entry) {
        guard !stopped, let app else { return }
        if case .next = prompt { hasEnded = true }
        let saved = app.downloaded(next) == nil ? prepared : nil
        if saved != nil { prepared = nil }
        stop()
        app.play(next, saved?.source, prepared: saved)
    }
    func skip(_ delta: Double) {
        seek(current + delta, jump: true)
    }

    func seek(_ seconds: Double, jump: Bool = false) {
        let length = total
        let writeTime: ((Int32) -> Void)? = vlc.map { engine in
            { millis in engine.time = VLCTime(int: millis) }
        }
        guard let goal = seeker.request(seconds, duration: length, jump: jump, av: av, vlc: writeTime) else { return }
        resume = 0
        audioRecovery.resetClock()
        prompts.resetClock()
        prompt = nil
        hasEnded = false
        avReachedEnd = false
        current = goal
        if let relay {
            Task { await relay.store.reposition(time: goal, duration: length) }
        }
    }
    func toggle() {
        waiting = 0
        if total > 0 && current >= total - 0.4 { seek(0) }
        status = ""
        if let vlc {
            if vlc.isPlaying { vlc.pause() } else { vlc.play() }
        } else if av.rate > 0 {
            av.pause()
        } else {
            av.playImmediately(atRate: speed)
        }
        playing.toggle()
    }
    func setSpeed(_ rate: Float) {
        speed = rate
        if let vlc { vlc.rate = rate } else if playing { av.rate = rate }
    }
    func saveOffline() {
        guard let app, let entry, let source, !saving, app.downloaded(entry) == nil else { return }
        if app.prefs.wifiOnly && app.cellular || relay == nil {
            app.queue(entry, chosen: source)
            savedCache = true
            return
        }
        guard let relay else { return }
        saving = true
        Task {
            let ext = relay.path.components(separatedBy: ".").last ?? "mp4"
            let name = UUID().uuidString + "." + ext
            let dest = Disk.folder.appending(path: name)
            defer { saving = false }
            do {
                try await relay.store.export(dest) { [weak self] f in
                    Task { @MainActor in self?.exportProgress = f }
                }
                if !app.prefs.downloads.contains(where: { $0.id == entry.id }) {
                    app.prefs.downloads.append(
                        Download(entry: entry, name: name, state: "Ready", progress: 1, bytes: Int64(relay.count)))
                    savedCache = true
                    await app.transfers.saveExtras(entry, source)
                } else {
                    try? FileManager.default.removeItem(at: dest)
                }
            } catch {
                try? FileManager.default.removeItem(at: dest)
                if stopped { app.queue(entry, chosen: source) } else { app.message = error.localizedDescription }
            }
        }
    }
    func stop() {
        guard !stopped else { return }
        stopped = true
        seeker.reset()
        endObserver = nil
        timingTask?.cancel()
        nextTask?.cancel()
        prepared?.proxy.stop()
        prepared = nil
        if let entry, current > 0 || hasEnded, source?.provider != "Trailer" {
            app?.mark(entry, time: hasEnded ? total : current, total: total)
        }
        app?.sync()
        task?.cancel()
        captionTask?.cancel()
        av.pause()
        av.replaceCurrentItem(with: nil)
        vlc?.stop()
        vlc?.drawable = nil
        vlc = nil
        relay?.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
