import AVFoundation
import Foundation
import TVVLCKit

extension TVPlayer {
    func avTracks(_ item: AVPlayerItem, url: URL) async {
        let sound = try? await item.asset.loadMediaSelectionGroup(for: .audible)
        guard !Task.isCancelled, !stopped, !usingVLC, item === av.currentItem else { return }
        audioGroup = sound
        if let sound, !sound.options.isEmpty {
            availableAudio = sound.options.enumerated().map { i, option in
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
            if !availableAudio.contains(where: \.playable) && canRetryWithVLC(url) {
                retryWithVLC(url)
                return
            }
            chooseAudio(current: avSelection(item, group: sound))
        } else {
            // Many MP4s leave their audio tracks ungrouped, so there is no list to choose from.
            let silent = await hasOnlyUnsupportedAudio(item.asset)
            guard !Task.isCancelled, !stopped, !usingVLC, item === av.currentItem else { return }
            if silent && canRetryWithVLC(url) {
                retryWithVLC(url)
                return
            }
        }
        let text = try? await item.asset.loadMediaSelectionGroup(for: .legible)
        guard !Task.isCancelled, !stopped, !usingVLC, item === av.currentItem else { return }
        subGroup = text
        func tracks(_ group: AVMediaSelectionGroup?) -> [TVTrack] {
            (group?.options ?? []).enumerated().map { i, o in
                TVTrack(
                    id: i, title: o.displayName, language: o.extendedLanguageTag ?? o.displayName,
                    forced: o.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
                        || SubtitlePolicy.forced(o.displayName))
            }
        }
        embedded = tracks(text)
        refreshTracks()
    }

    private func avSelection(_ item: AVPlayerItem, group: AVMediaSelectionGroup) -> Int {
        guard let active = item.currentMediaSelection.selectedMediaOption(in: group) else { return -1 }
        return group.options.firstIndex(of: active) ?? -1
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

    private func canRetryWithVLC(_ url: URL) -> Bool {
        !usingVLC && !["m3u8", "m3u", "mpd"].contains(url.pathExtension.lowercased())
    }

    private func retryWithVLC(_ url: URL) {
        resume = max(resume, current)
        startVLC(url)
    }

    private func vlcAudio(_ engine: VLCMediaPlayer) -> [AudioTrack] {
        let metadata = (engine.media?.tracksInformation as? [JSON] ?? []).filter {
            $0.str(VLCMediaTracksInformationType) == VLCMediaTracksInformationTypeAudio
        }
        return zip(engine.audioTrackNames, engine.audioTrackIndexes).compactMap { name, index in
            guard let label = name as? String, let id = (index as? NSNumber)?.intValue, id >= 0 else { return nil }
            let info = metadata.first { ($0[VLCMediaTracksInformationId] as? NSNumber)?.intValue == id } ?? [:]
            let language = info.str(VLCMediaTracksInformationLanguage)
            let code = (info[VLCMediaTracksInformationCodec] as? NSNumber)?.uint32Value ?? 0
            let fourCC = withUnsafeBytes(of: code.littleEndian) { String(decoding: $0, as: UTF8.self) }
            let description = info.str(VLCMediaTracksInformationDescription)
            return AudioTrack(
                id: id,
                name: description.isEmpty || label.localizedCaseInsensitiveContains(description)
                    ? label : label + " • " + description,
                lang: language == "und" ? label : language.or(label), codec: AudioTrack.format(fourCC),
                channels: (info[VLCMediaTracksInformationAudioChannelsNumber] as? NSNumber)?.intValue ?? 0)
        }
    }

    func refreshVLC(_ engine: VLCMediaPlayer) {
        let sounds = "\(String(describing:engine.audioTrackIndexes))|\(String(describing:engine.audioTrackNames))"
        if sounds != audioSignature {
            audioSignature = sounds
            availableAudio = vlcAudio(engine)
            chooseAudio(current: Int(engine.currentAudioTrackIndex))
        }
        let sig = "\(String(describing:engine.videoSubTitlesIndexes))|\(String(describing:engine.videoSubTitlesNames))"
        guard sig != trackSignature else { return }
        trackSignature = sig
        func tracks(_ names: [Any]?, _ values: [Any]?) -> [TVTrack] {
            zip(names ?? [], values ?? []).compactMap { name, id in
                guard let label = name as? String, let n = id as? NSNumber, n.intValue >= 0 else { return nil }
                return TVTrack(id: n.intValue, title: label, language: label, forced: SubtitlePolicy.forced(label))
            }
        }
        embedded = tracks(engine.videoSubTitlesNames, engine.videoSubTitlesIndexes)
        if mkv.count == embedded.count {
            for i in embedded.indices {
                embedded[i].language = mkv[i].language
                embedded[i].forced = embedded[i].forced || mkv[i].forced || SubtitlePolicy.forced(mkv[i].name)
                embedded[i].title = mkv[i].name.or(embedded[i].title)
            }
        }
        refreshTracks()
    }
    func refreshTracks() {
        subtitles =
            embedded
            + extra.enumerated().map { i, t in
                TVTrack(id: 100000 + i, title: t.name.or(t.lang), language: t.lang, forced: t.forced)
            }
        applyPolicy()
    }
    private func chooseAudio(current: Int) {
        guard
            let id = audioRecovery.choice(
                availableAudio, preferred: library?.profile.audio ?? "en", current: current, surround: true)
        else { return }
        if id != audioID { selectAudio(id, automatic: true) }
    }
    /// Moves to another track, or to VLC, when the chosen track never produces sound.
    func checkAudio(_ url: URL) {
        guard audioRecovery.checking, audioID >= 0 else { return }
        let evidence: AudioRecovery.Evidence
        var pictures: Int32 = 0
        if let vlc, let stats = vlc.media?.statistics {
            pictures = stats.displayedPictures
            if vlc.currentAudioTrackIndex != Int32(audioID) {
                evidence = .selection(false)
            } else if stats.decodedVideo > 0 || pictures > 0 {
                evidence = .buffers(stats.playedAudioBuffers)
            } else {
                evidence = .unknown
            }
        } else if let item = av.currentItem, let group = audioGroup, item.status == .readyToPlay {
            evidence = .selection(
                avSelection(item, group: group) == audioID && group.options.indices.contains(audioID)
                    && group.options[audioID].isPlayable)
        } else {
            return
        }
        guard audioRecovery.rejected(audioID, time: current, playing: playing, evidence: evidence, pictures: pictures)
        else { return }
        let previous = audioID
        chooseAudio(current: previous)
        if previous != audioID, let vlc, vlc.isSeekable {
            // A dead audio clock can leave the demuxer far ahead of the picture.
            vlc.time = VLCTime(int: Int32(clamping: Int(current * 1000)))
        } else if previous == audioID && canRetryWithVLC(url) {
            retryWithVLC(url)
        }
    }
    func selectAudio(_ id: Int, automatic: Bool = false) {
        guard availableAudio.contains(where: { $0.id == id && $0.playable }) else { return }
        audioRecovery.selected(id, manually: !automatic)
        if let vlc {
            if vlc.currentAudioTrackIndex != Int32(id) { vlc.currentAudioTrackIndex = Int32(id) }
        } else if let group = audioGroup, group.options.indices.contains(id) {
            if let item = av.currentItem, avSelection(item, group: group) != id {
                item.select(group.options[id], in: group)
            }
        }
        audioID = id
        applyPolicy()
    }
    func applyPolicy() {
        guard !manuallySelected, let prefs = library?.profile else { return }
        let spoken = availableAudio.first { $0.id == audioID }?.lang ?? ""
        let index = SubtitlePolicy.choose(
            mode: prefs.mode, language: prefs.language, audio: spoken,
            tracks: subtitles.map { ($0.language, $0.forced) })
        selectSubtitle(index.map { subtitles[$0].id } ?? -1, automatic: true)
    }
    func selectSubtitle(_ id: Int, automatic: Bool = false) {
        manuallySelected = !automatic
        if id >= 100000 && subtitleID == id && (captionTask != nil || !cues.isEmpty) { return }
        if subtitleID != id { subtitleID = id }
        cues = []
        caption = ""
        captionTask?.cancel()
        captionTask = nil
        if let vlc {
            let index: Int32 = (0..<100000).contains(id) ? Int32(id) : -1
            if vlc.currentVideoSubTitleIndex != index { vlc.currentVideoSubTitleIndex = index }
        } else if let group = subGroup {
            let option = group.options.indices.contains(id) ? group.options[id] : nil
            if let item = av.currentItem, item.currentMediaSelection.selectedMediaOption(in: group) != option {
                item.select(option, in: group)
            }
        }
        guard extra.indices.contains(id - 100000), let url = extra[id - 100000].url.web else { return }
        captionTask = Task { [weak self] in
            defer { if !Task.isCancelled { self?.captionTask = nil } }
            guard let (data, _) = try? await API.session.data(from: url), data.count < 5_000_000, !Task.isCancelled
            else { return }
            let parsed = await Task.detached(priority: .utility) { Cue.parse(data) }.value
            guard !Task.isCancelled else { return }
            self?.cues = parsed
        }
    }
}
