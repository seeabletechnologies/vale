import Foundation

/// IDs are AVMediaSelectionGroup offsets or VLC elementary stream IDs. Neither
/// is an index into the filtered, preference-ordered list.
struct AudioTrack: Identifiable, Equatable {
    let id: Int
    let name: String
    let lang: String
    var codec = ""
    var channels = 0
    var playable = true
    var auxiliary = false

    var label: String {
        var text = name
        if !codec.isEmpty && !name.localizedCaseInsensitiveContains(codec) { text += " • " + codec }
        if channels > 0 && !name.contains(".1") && !name.localizedCaseInsensitiveContains("stereo") {
            text += channels == 2 ? " • Stereo" : " • \(channels) ch"
        }
        return playable ? text : text + " • Unavailable"
    }

    static func format(_ code: String) -> String {
        switch code.clean.lowercased() {
        case "aac", "mp4a", "aach", "aacl", "aacp", "aace": "AAC"
        case "a52", "ac-3", "ac3": "AC-3"
        case "eac3", "ec-3", "ec+3": "E-AC-3"
        case "trhd", "mlpa", "mlp", "truehd": "TrueHD"
        case "dtsh", "dtsl", "dtsc", "dts": "DTS"
        case ".mp3", "mpga", "mp3": "MP3"
        case "flac": "FLAC"
        case "opus": "Opus"
        case "alac": "ALAC"
        case "lpcm", "s16l", "s24l", "s32l": "PCM"
        default: ""
        }
    }

    var alternate: Bool {
        let text = name.lowercased()
        return auxiliary || ["commentary", "audio description", "descriptive audio", "described video", "director’s comments"]
            .contains(where: text.contains)
    }

    private func risk(surround: Bool) -> Int {
        let text = (name + " " + codec).lowercased()
        // VLC and tvOS decode E-AC-3, Atmos on E-AC-3 and DTS. Neither decodes TrueHD.
        if surround { return codec == "TrueHD" || codec.isEmpty && text.contains("truehd") ? 3 : 0 }
        if ["truehd", "true hd", "atmos", "dts"].contains(where: text.contains) { return 3 }
        if channels > 6 || ["e-ac-3", "eac3", "dd+", "ddp", "dolby digital plus", "7.1"].contains(where: text.contains) {
            return 2
        }
        return 0
    }

    static func best(
        in tracks: [AudioTrack], preferred: String, current: Int, excluding failed: Set<Int> = [],
        surround: Bool = false
    ) -> AudioTrack? {
        let currentLanguage = tracks.first { $0.id == current }?.lang ?? ""
        func rank(_ track: AudioTrack) -> (Int, Int, Int, Int) {
            let language = SubtitlePolicy.matches(track.lang, preferred) ? 0 : track.lang == currentLanguage ? 1 : 2
            return (track.alternate ? 1 : 0, language, track.risk(surround: surround), track.id == current ? 0 : 1)
        }
        return tracks.filter {
            $0.playable && !failed.contains($0.id) && (failed.isEmpty || !$0.alternate)
        }.min { rank($0) < rank($1) }
    }
}

/// Monitor output during startup, never sample loudness. A silent PCM buffer
/// is just as valid as a loud one. A new player gets a new recovery history.
struct AudioRecovery {
    private(set) var failed = Set<Int>()
    private(set) var pinned: Int?
    private var lastTime: Double?
    private var lastPictures: Int32 = 0
    private var lastTick = 0.0
    private var lastBuffers: Int32?
    private var withoutAudio = 0.0
    private var withAudio = 0.0
    private var finished = false
    var checking: Bool { pinned == nil && !finished }

    mutating func selected(_ id: Int, manually: Bool) {
        pinned = manually ? id : nil
        finished = false
        resetClock()
    }

    mutating func resetClock() {
        lastTime = nil
        lastBuffers = nil
        withoutAudio = 0
        withAudio = 0
    }

    func choice(_ tracks: [AudioTrack], preferred: String, current: Int, surround: Bool = false) -> Int? {
        if let pinned, tracks.contains(where: { $0.id == pinned && $0.playable }) { return pinned }
        return AudioTrack.best(
            in: tracks, preferred: preferred, current: current, excluding: failed, surround: surround)?.id
    }

    enum Evidence {
        case selection(Bool)
        case buffers(Int32)
        case unknown
    }

    /// Some demuxers use the audio clock, which may stay at zero even when
    /// video frames are being presented. Count that progress independently.
    mutating func rejected(
        _ id: Int, time: Double, playing: Bool, evidence: Evidence, pictures: Int32 = 0,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        guard checking, id >= 0 else { return false }
        guard playing, time.isFinite else {
            resetClock()
            return false
        }
        let previous = lastTime
        let frameTime = pictures > lastPictures ? now - lastTick : 0
        lastPictures = pictures
        lastTick = now
        lastTime = time
        let healthy: Bool
        switch evidence {
        case .unknown:
            resetClock()
            return false
        case .selection(let accepted): healthy = accepted
        case .buffers(let count):
            let prior = lastBuffers
            lastBuffers = count
            guard let prior, count >= prior else {
                withoutAudio = 0
                withAudio = 0
                return false
            }
            healthy = count > prior
        }
        guard let previous else { return false }
        let delta = time - previous
        if delta < 0 || delta > 2 {
            resetClock()
            return false
        }
        let elapsed = min(0.5, delta > 0 ? delta : frameTime)
        guard elapsed > 0 else { return false }
        if healthy {
            withoutAudio = 0
            withAudio += elapsed
            if withAudio >= 3 { finished = true }
        } else {
            withoutAudio += elapsed
        }
        guard withoutAudio >= 5 else { return false }
        finished = true
        return failed.insert(id).inserted
    }
}

