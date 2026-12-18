import AVFoundation
import SwiftUI

private struct Screen: UIViewRepresentable {
    let player: TVPlayer
    let useVLC: Bool
    final class Video: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var display: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> UIView {
        if useVLC { return player.drawable }
        let host = Video()
        host.display.player = player.av
        host.display.videoGravity = .resizeAspect
        return host
    }
    func updateUIView(_ view: UIView, context: Context) {}
}

struct TVCinema: View {
    @EnvironmentObject var app: TVLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    let request: TVRequest
    @StateObject private var player = TVPlayer()
    @State private var controls = false
    @State private var hideTask: Task<Void, Never>?
    @State private var sheet: Panel?
    @State private var replacement: Stream?
    @FocusState private var focus: Target?
    enum Panel: String, Identifiable {
        case tracks, sources
        var id: String { rawValue }
    }
    enum Target { case video, play, skip, rewind, forward, stay, audio, next, provider, close, timeline }
    var entry: Entry { player.entry ?? request.entry }
    var hasPrompt: Bool { player.prompt != nil && sheet == nil && player.failure == nil }
    var fraction: Double { player.duration > 0 ? min(1, player.current / player.duration) : 0 }
    // The same curves as the iPhone player: settle in gently, leave quickly.
    private var controlsMotion: Animation {
        if reduced { return .linear(duration: 0.13) }
        return controls
            ? .timingCurve(0.18, 0.8, 0.26, 1, duration: 0.24)
            : .easeIn(duration: 0.16)
    }
    private func drift(_ distance: CGFloat) -> AnyTransition {
        reduced ? .opacity : .offset(y: distance).combined(with: .opacity)
    }
    var body: some View {
        ZStack {
            Color.black
            Screen(player: player, useVLC: player.usingVLC).id(player.usingVLC).allowsHitTesting(false)
                .opacity(player.visible ? 1 : 0)
                .animation(.easeOut(duration: 0.25), value: player.visible)
            if player.needsConsent {
                VStack(spacing: 32) {
                    Text("Play on this Apple TV?").font(.title.bold())
                    Text(
                        "Vale will connect directly to BitTorrent peers. They can see your IP address and you may upload pieces while watching. Only play media you have permission to share."
                    )
                    .frame(maxWidth: 1090).multilineTextAlignment(.center).lineSpacing(6)
                    HStack(spacing: 28) {
                        Button("Play Once") { player.allowTorrent(remember: false) }.buttonStyle(
                            TVPill(primary: true))
                        Button("Always Allow") { player.allowTorrent(remember: true) }.buttonStyle(TVPill())
                        Button("Cancel") {
                            player.stop()
                            dismiss()
                        }.buttonStyle(TVPill())
                    }
                }
            } else if let message = player.failure {
                VStack(spacing: 34) {
                    Text("Unable to play").font(.title.bold())
                    Text(message).frame(maxWidth: 980).multilineTextAlignment(.center)
                    HStack(spacing: 25) {
                        if !request.trailer {
                            Button("Choose Source") { sheet = .sources }.buttonStyle(TVPill(primary: true))
                        }
                        Button("Back") { dismiss() }.buttonStyle(TVPill())
                    }
                }
            } else {
                if !controls {
                    Button {
                        reveal()
                    } label: {
                        Color.clear.frame(width: 64, height: 64).contentShape(Rectangle())
                    }
                    .buttonStyle(TVUnstyled()).focusEffectDisabled().focused($focus, equals: .video)
                    .accessibilityLabel("Show controls")
                    .onMoveCommand { move in
                        if move == .left { player.skip(-10) }
                        if move == .right { player.skip(10) }
                        reveal()
                    }
                }
                if !player.status.isEmpty {
                    VStack(spacing: 24) {
                        ProgressView()
                        Text(player.status)
                    }.padding(35).background(.thinMaterial, in: .rect(cornerRadius: 30)).transition(.opacity)
                }
                // Separate layers, so the shading fades in place while the two bars drift apart.
                // They stay in place while hidden: tvOS drops a removed button that has focus without fading it.
                LinearGradient(
                    colors: [.black.opacity(0.81), .clear, .clear, .black.opacity(0.94)], startPoint: .top,
                    endPoint: .bottom
                ).allowsHitTesting(false).opacity(controls ? 1 : 0)
                bar(header, at: .top, drift: -36)
                bar(transport, at: .bottom, drift: 36)
                if !player.caption.isEmpty {
                    Text(player.caption).font(.system(size: 46, weight: .medium))
                        .multilineTextAlignment(.center).padding(10).background(
                            .black.opacity(0.72), in: .rect(cornerRadius: 9)
                        )
                        .frame(maxWidth: 1470, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, (controls ? 290 : 80) + (hasPrompt ? 110 : 0)).allowsHitTesting(false)
                        .animation(reduced ? nil : controlsMotion, value: controls)
                }
                if hasPrompt, let prompt = player.prompt {
                    prompts(prompt).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.trailing, 90).padding(.bottom, controls ? 270 : 74)
                        .animation(reduced ? nil : controlsMotion, value: controls)
                        .transition(drift(26))
                }
            }
        }
        .ignoresSafeArea()
        .animation(controlsMotion, value: controls)
        .animation(.easeOut(duration: 0.2), value: hasPrompt)
        .animation(.easeOut(duration: 0.2), value: player.status.isEmpty)
        .onPlayPauseCommand {
            if player.failure == nil && !player.needsConsent && player.started {
                player.toggle()
                reveal()
            }
        }
        .onExitCommand { back() }
        // With a keyboard, Escape would otherwise close the cover without running the command above.
        .onKeyPress(.escape) {
            back()
            return .handled
        }
        .defaultFocus($focus, .play)
        // The buttons can only take focus once they are enabled again.
        .onChange(of: controls) { if controls { focus = .play } }
        .onChange(of: focus) { scheduleHide() }
        .onChange(of: player.playing) { scheduleHide() }
        .onChange(of: player.ended) { if player.ended && !hasPrompt { reveal() } }
        .onChange(of: hasPrompt) {
            if hasPrompt && !controls { focus = .skip }
            if !hasPrompt && !controls { focus = .video }
        }
        .onChange(of: phase) {
            player.blocked = phase != .active || sheet != nil
            if phase != .active {
                player.record()
                if player.playing { player.toggle() }
            } else if player.resumes {
                player.resumes = false
                if player.started && !player.playing { player.toggle() }
            }
        }
        .onChange(of: sheet) {
            player.blocked = sheet != nil || phase != .active
            scheduleHide()
        }
        .sheet(
            item: $sheet,
            onDismiss: {
                if let replacement {
                    player.stop()
                    app.play(entry, replacement)
                } else {
                    reveal()
                }
            }
        ) { panel in
            if panel == .tracks {
                TVTrackList(player: player)
            } else {
                TVSources(entry: entry) { stream in
                    replacement = stream
                    sheet = nil
                }.environmentObject(app)
            }
        }
        .task { await player.start(request, library: app) }
        .onDisappear {
            hideTask?.cancel()
            player.stop()
        }
    }
    func reveal() {
        controls = true
        focus = .play
        scheduleHide()
    }
    func back() {
        if controls {
            hide()
        } else {
            player.stop()
            dismiss()
        }
    }
    func hide() {
        hideTask?.cancel()
        controls = false
        focus = hasPrompt ? .skip : .video
    }
    func scheduleHide() {
        hideTask?.cancel()
        guard player.playing, controls, sheet == nil else { return }
        hideTask = Task {
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            if player.playing && sheet == nil { hide() }
        }
    }
    func time(_ seconds: Double) -> String {
        let n = Int(max(0, min(seconds, 9_999_999)))
        return n >= 3600
            ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
            : String(format: "%d:%02d", n / 60, n % 60)
    }
    func bar(_ content: some View, at edge: Alignment, drift: CGFloat) -> some View {
        content.disabled(!controls)
            .frame(maxHeight: .infinity, alignment: edge).padding(.horizontal, 90).padding(.vertical, 67)
            .opacity(controls ? 1 : 0).offset(y: controls || reduced ? 0 : drift)
            .allowsHitTesting(controls).accessibilityHidden(!controls)
    }
    var header: some View {
        HStack(spacing: 25) {
            Button {
                player.stop()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(TVPill(round: true)).focused($focus, equals: .close).accessibilityLabel("Back")
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.show.name).font(.system(size: 45, weight: .bold)).lineLimit(1)
                if entry.show.series {
                    Text(entry.ep.tileLabel).font(.system(size: 29)).foregroundStyle(.white.opacity(0.9))
                }
            }
            Spacer()
            if player.buffered > 1 { Text("\(time(player.buffered)) buffered").font(.system(size: 26)) }
        }
    }
    var transport: some View {
        VStack(alignment: .leading, spacing: 27) {
            HStack(spacing: 25) {
                Text(time(player.current))
                GeometryReader { bar in
                    Capsule().fill(.white.opacity(0.32))
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.vale).frame(width: bar.size.width * fraction)
                        }
                        .overlay(alignment: .leading) {
                            Circle().fill(.white).frame(
                                width: focus == .timeline ? 34 : 22, height: focus == .timeline ? 34 : 22
                            )
                            .offset(x: bar.size.width * fraction - 11)
                        }
                }
                .animation(reduced ? nil : .easeOut(duration: 0.14), value: player.current)
                .frame(height: 10).padding(.vertical, 21)
                    .focusable(controls).focused($focus, equals: .timeline).focusEffectDisabled()
                    .accessibilityLabel("Playback position")
                    .onMoveCommand { direction in
                        switch direction {
                        case .left: player.skip(-30)
                        case .right: player.skip(30)
                        case .up: focus = hasPrompt ? .skip : .close
                        case .down: focus = .play
                        default: break
                        }
                        scheduleHide()
                    }
                Text("−" + time(player.duration - player.current))
            }.monospacedDigit().font(.system(size: 29, weight: .semibold))
            HStack(spacing: 26) {
                Button {
                    player.skip(-10)
                    scheduleHide()
                } label: {
                    Image(systemName: "gobackward.10")
                }
                .buttonStyle(TVPill(round: true)).focused($focus, equals: .rewind).accessibilityLabel(
                    "Rewind ten seconds")
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                }
                .buttonStyle(TVPill(round: true)).focused($focus, equals: .play).accessibilityLabel(
                    player.playing ? "Pause" : "Play")
                Button {
                    player.skip(10)
                    scheduleHide()
                } label: {
                    Image(systemName: "goforward.10")
                }
                .buttonStyle(TVPill(round: true)).focused($focus, equals: .forward).accessibilityLabel(
                    "Forward ten seconds")
                Spacer()
                if player.next != nil && !hasPrompt {
                    Button("Next Episode") { player.advance() }.buttonStyle(TVPill()).focused($focus, equals: .next)
                }
                Button("Audio & Subtitles") { sheet = .tracks }.buttonStyle(TVPill()).focused(
                    $focus, equals: .audio)
                if !request.trailer {
                    Button("Sources") { sheet = .sources }.buttonStyle(TVPill()).focused($focus, equals: .provider)
                }
            }
        }
    }
    func prompts(_ prompt: EpisodePrompt) -> some View {
        HStack(spacing: 24) {
            switch prompt {
            case .skip(let kind, let time):
                Button(kind.rawValue) { player.seek(time) }.buttonStyle(TVPill(primary: true)).focused(
                    $focus, equals: .skip)
            case .next(let seconds):
                if player.auto {
                    Button(player.ended ? "Stay Here" : "Watch Credits") { player.cancelNext() }.buttonStyle(
                        TVPill()
                    ).focused($focus, equals: .stay)
                }
                Button {
                    player.advance()
                } label: {
                    Label("Next Episode" + (seconds.map { "   \($0)" } ?? ""), systemImage: "play.fill")
                        .monospacedDigit()
                }.buttonStyle(TVPill(primary: true)).focused($focus, equals: .skip)
            }
        }.focusSection()
    }
}

struct TVTrackList: View {
    @ObservedObject var player: TVPlayer
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List {
            Section("Audio") {
                if player.availableAudio.isEmpty { Text("Original audio") }
                ForEach(player.availableAudio) { track in
                    Button((player.audioID == track.id ? "✓   " : "") + track.label) {
                        player.selectAudio(track.id)
                    }.disabled(!track.playable)
                }
            }
            Section("Subtitles for this video") {
                Button(
                    (player.manuallySelected ? "" : "✓   ")
                        + "Use default (\(player.library?.profile.mode ?? "Forced Only"))"
                ) {
                    player.manuallySelected = false
                    player.applyPolicy()
                }
                Button(player.subtitleID == -1 ? "✓   Off" : "Off") { player.selectSubtitle(-1) }
                ForEach(player.subtitles) { track in
                    Button(
                        (player.subtitleID == track.id ? "✓   " : "") + track.title
                            + (track.forced ? "  •  Forced" : "")
                    ) {
                        player.selectSubtitle(track.id)
                    }
                }
            }
            Button("Done") { dismiss() }
        }
    }
}
