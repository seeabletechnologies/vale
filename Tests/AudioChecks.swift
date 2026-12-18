import Foundation

func checkAudio() {
    let atmos = AudioTrack(id: 41, name: "English — Dolby Atmos", lang: "en-US", codec: "TrueHD", channels: 8)
    let stereo = AudioTrack(id: 7, name: "Main", lang: "eng", codec: "AAC", channels: 2)
    let french = AudioTrack(id: 2, name: "Français", lang: "fra", codec: "AAC")
    let commentary = AudioTrack(id: 5, name: "English commentary", lang: "eng", codec: "AAC")
    let described = AudioTrack(id: 8, name: "Descriptive", lang: "eng", codec: "AAC", auxiliary: true)
    let choices = [atmos, french, commentary, described, stereo]
    func first(_ tracks: [AudioTrack], current: Int = 41) -> Int? {
        AudioTrack.best(in: tracks, preferred: "en", current: current)?.id
    }
    check(first(choices) == 7, "prefer a compatible main track over Atmos in the same language")
    check(first([atmos, french]) == 41, "keep Atmos when it is the only main track in the preferred language")
    check(first([commentary, described, atmos]) == 41, "avoid commentary and descriptive audio")
    check(first([french, stereo], current: 2) == 7, "language before default track")
    var unsupported = stereo
    unsupported.playable = false
    check(first([unsupported, atmos]) == 41 && first([unsupported]) == nil, "filter unplayable AV options")
    let dd = AudioTrack(id: 16, name: "Main", lang: "en", codec: AudioTrack.format("ec-3"))
    check(first([dd, stereo], current: 16) == 7, "recognize unlabelled Dolby Digital Plus")
    check(AudioTrack.format("trhd") == "TrueHD" && AudioTrack.format("mp4a") == "AAC", "VLC audio codecs")
    check(AudioTrack.format("aac ") == "AAC" && AudioTrack.format("ac-3") == "AC-3", "AV audio codecs")
    check(stereo.label == "Main • AAC • Stereo", "distinguish identically named tracks in the menu")
    let surround = AudioTrack(id: 1, name: "Main", lang: "en", codec: "E-AC-3", channels: 6)
    func tv(_ tracks: [AudioTrack], current: Int) -> Int? {
        AudioTrack.best(in: tracks, preferred: "en", current: current, surround: true)?.id
    }
    check(tv([surround, stereo], current: 1) == 1 && first([surround, stereo], current: 1) == 7,
          "TV keeps surround sound it can decode, iPhone prefers the compatible track")
    check(tv([atmos, surround], current: 41) == 1 && tv([atmos, french], current: 41) == 41,
          "TV avoids TrueHD but keeps the preferred language")
    var recovery = AudioRecovery()
    recovery.selected(7, manually: false)
    func run(_ start: Int, _ end: Int, _ evidence: AudioRecovery.Evidence, id: Int = 7, playing: Bool = true) -> Int {
        (start...end).filter {
            recovery.rejected(id, time: Double($0) / 2, playing: playing, evidence: evidence)
        }.count
    }
    check(run(0, 20, .unknown) == 0, "absent statistics are inconclusive")
    check(run(21, 50, .buffers(0), playing: false) == 0, "paused player never changes tracks")
    check(run(51, 58, .buffers(0)) == 0 && run(200, 207, .buffers(0)) == 0, "seek restarts startup grace")
    check(run(208, 230, .buffers(0)) == 1, "switch once after five seconds with no output")
    check(recovery.choice(choices, preferred: "en", current: 7) == 41, "retry same language before a dub")
    recovery.selected(41, manually: false)
    check(run(0, 12, .selection(false), id: 41) == 1, "AV selection rejection triggers recovery")
    check(recovery.choice([atmos, stereo, commentary], preferred: "en", current: 41) == nil, "no looping or auto-commentary")
    recovery.selected(41, manually: true)
    check(run(0, 30, .buffers(0), id: 41) == 0, "manual decision disables retries")
    check(recovery.choice(choices, preferred: "en", current: 7) == 41, "manual choice survives track refresh")
    recovery = AudioRecovery()
    for n in 0...30 {
        let rejected = recovery.rejected(7, time: Double(n) / 2, playing: true, evidence: .buffers(Int32(n)))
        precondition(!rejected)
    }
    check(!recovery.checking && recovery.failed.isEmpty, "real buffers count even during silence")
    recovery = AudioRecovery()
    check((0...25).allSatisfy {
        !recovery.rejected(7, time: 0, playing: true, evidence: .buffers(1), pictures: 5, now: Double($0))
    }, "clock and frames both frozen during buffering")
    check((0...20).filter {
        recovery.rejected(7, time: 0, playing: true, evidence: .buffers(1), pictures: Int32(6 + $0), now: 26 + Double($0) / 2)
    }.count == 1, "advance by video frames when broken audio freezes VLC time")
}

