import AVKit
import MobileVLCKit
import SwiftUI

final class Screen: UIView {
    var video: AVPlayerLayer?
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video?.frame = bounds
        CATransaction.commit()
    }
}
struct Picture: UIViewRepresentable {
    let model: Player
    let vlc: Bool
    func makeUIView(context: Context) -> UIView {
        if vlc { return model.surface }
        let view = Screen()
        view.video = model.layer
        view.layer.addSublayer(model.layer)
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
struct Airplay: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .systemRed
        view.prioritizesVideoDevices = true
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
struct Cinema: View {
    @EnvironmentObject var app: Store
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let play: Playback
    @StateObject var player = Player()
    @AppStorage(PlayerOrientation.preference) private var landscapeLock = false
    @State var controls = true
    @State var panel = ""
    @State var locked = false
    @State private var zoom = VideoZoom()
    @GestureState private var pinch: CGFloat = 1
    @State var scrubbing = false
    @State var scrub = 0.0
    @State private var thumbnail: UIImage?
    @State var hide: Task<Void, Never>?
    var e: Entry { play.entry }
    private var controlsMotion: Animation {
        if reduceMotion { return .linear(duration: 0.13) }
        return controls
            ? .timingCurve(0.18, 0.8, 0.26, 1, duration: 0.24)
            : .easeIn(duration: 0.16)
    }
    private var travel: CGFloat { controls || reduceMotion ? 0 : 14 }
    private var blocked: Bool { locked || scrubbing || !panel.isEmpty }
    private var visiblePrompt: EpisodePrompt? {
        blocked || !player.status.isEmpty ? nil : player.prompt
    }
    var body: some View {
        PlayerStage(locked: landscapeLock) { width, turned in
            let compact = width < 550
            ZStack {
                Color.black.ignoresSafeArea()
                GeometryReader { viewport in
                    let scale = zoom.scale(video: player.videoSize, viewport: viewport.size, pinch: pinch)
                    Picture(model: player, vlc: player.useVLC)
                        .id(player.useVLC)
                        .frame(width: viewport.size.width, height: viewport.size.height)
                        .scaleEffect(scale)
                        .animation(pinch == 1 && !reduceMotion ? .smooth(duration: 0.23) : nil, value: scale)
                }
                .clipped().ignoresSafeArea().allowsHitTesting(false)
                HStack(spacing: 0) {
                    seekZone(-10)
                    seekZone(10)
                }.ignoresSafeArea()
                if !player.caption.isEmpty {
                    VStack {
                        Spacer()
                        Text(player.caption).font(.system(size: app.prefs.subSize, weight: .medium))
                            .multilineTextAlignment(.center)
                            .padding(6).background(
                                .black.opacity(app.prefs.subBackground ? 0.7 : 0), in: .rect(cornerRadius: 6)
                            ).padding(.horizontal, 36)
                            .padding(.bottom, (controls ? 112 : 24) + (visiblePrompt == nil ? 0 : 54))
                    }
                    .allowsHitTesting(false)
                    .animation(reduceMotion ? nil : controlsMotion, value: controls)
                }
                if let error = player.message {
                    VStack(spacing: 18) {
                        Image(systemName: "exclamationmark.triangle").font(.title)
                        Text(error).multilineTextAlignment(.center)
                        Button("Choose Source") { panel = "Sources" }.buttonStyle(.glassProminent).tint(.white)
                            .foregroundStyle(.black)
                        Button("Back") { dismiss() }
                    }.padding(26).background(.black.opacity(0.9), in: .rect(cornerRadius: 24)).padding()
                } else {
                    if !player.status.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text(player.status).font(.footnote)
                            if player.waiting > 0 { Button("Play now") { player.toggle() }.buttonStyle(.glass) }
                        }.padding().background(.black.opacity(0.7), in: .rect(cornerRadius: 13))
                    }
                    if locked {
                        Button("Unlock", systemImage: "lock.open") {
                            locked = false
                            show()
                        }.buttonStyle(.glass)
                            .opacity(controls ? 1 : 0).allowsHitTesting(controls).accessibilityHidden(!controls)
                            .animation(controlsMotion, value: controls)
                    } else {
                        ZStack {
                            LinearGradient(
                                colors: [
                                    .black.opacity(0.62), .black.opacity(0.12), .black.opacity(0.12),
                                    .black.opacity(0.8),
                                ],
                                startPoint: .top, endPoint: .bottom
                            ).ignoresSafeArea().allowsHitTesting(false)
                            VStack {
                                top(compact).offset(y: -travel)
                                Spacer()
                                bottom(compact).offset(y: travel)
                            }.padding(.horizontal, turned ? 56 : compact ? 14 : 20).padding(.vertical, 12)
                            if player.status.isEmpty {
                                transport.scaleEffect(controls || reduceMotion ? 1 : 0.93)
                            }
                        }
                        .opacity(controls ? 1 : 0)
                        .allowsHitTesting(controls).accessibilityHidden(!controls)
                        .animation(controlsMotion, value: controls)
                    }
                    Color.clear.allowsHitTesting(false)
                        .overlay(alignment: .bottomTrailing) {
                            if let prompt = visiblePrompt {
                                EpisodeButtons(
                                    prompt: prompt, canCancel: app.prefs.autoNext && !e.show.sample,
                                    ended: player.hasEnded,
                                    skip: { player.seek($0) }, cancel: { player.watchCredits() },
                                    advance: { if let next = player.nextEpisode { player.advance(next) } }
                                )
                                .transition(reduceMotion ? .opacity : .offset(y: 10).combined(with: .opacity))
                            }
                        }
                        .padding(.bottom, controls ? 118 : 18).padding(.horizontal, turned ? 56 : 16)
                        .animation(reduceMotion ? nil : controlsMotion, value: controls)
                        .animation(.easeOut(duration: 0.2), value: visiblePrompt != nil)
                }
            }
            .simultaneousGesture(
                MagnifyGesture(minimumScaleDelta: 0.025)
                    .updating($pinch) { value, scale, _ in scale = value.magnification }
                    .onEnded { value in zoom.finishPinch(value.magnification) },
                isEnabled: !locked && !scrubbing && panel.isEmpty && player.message == nil)
        }
        .tint(.white).statusBarHidden().persistentSystemOverlays(.hidden)
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            await player.start(play, app: app)
        }
        .onChange(of: player.playing) { _, on in
            if on {
                show()
            } else {
                controls = true
                hide?.cancel()
            }
        }
        .onChange(of: landscapeLock) { show() }
        .onChange(of: blocked) { player.controlsBlocked = blocked }
        .onChange(of: panel) { _, name in
            if name.isEmpty { show() } else { hide?.cancel() }
        }
        .onDisappear {
            hide?.cancel()
            player.stop()
        }
        .sheet(
            isPresented: Binding(
                get: { !panel.isEmpty },
                set: { if !$0 { panel = "" } })
        ) {
            if panel == "Sources" {
                Sources(entry: e)
            } else {
                NavigationStack {
                    List {
                        if panel == "Audio & Subtitles" {
                            audioSheet
                        } else if panel == "Episodes" {
                            ForEach(e.show.episodes) { ep in
                                ChoiceRow(ep.label, ep.id == e.ep.id) {
                                    panel = ""
                                    app.play(Entry(show: e.show, ep: ep))
                                }.disabled(!ep.available)
                            }
                        } else {
                            travelSheet
                        }
                    }.tint(.white).navigationTitle(panel).navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            Button("Done") { panel = "" }
                        }
                }.presentationDetents([.fraction(0.62), .large]).preferredColorScheme(.dark).tint(.white)
            }
        }
    }
    func seekZone(_ delta: Double) -> some View {
        Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) {
            if !locked {
                player.skip(delta)
                show()
            }
        }.onTapGesture {
            if controls {
                hide?.cancel()
                controls = false
            } else {
                show()
            }
        }
    }
    func show() {
        controls = true
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled && player.playing && !scrubbing && panel.isEmpty {
                controls = false
            }
        }
    }
    func top(_ compact: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down").frame(width: 40, height: 40)
            }.glassEffect(.regular, in: .circle).accessibilityLabel("Close")
            VStack(alignment: .leading) {
                Text(e.show.name).bold()
                if e.show.series { Text(e.ep.label).font(.caption) }
            }.lineLimit(1)
            Spacer()
            Button {
                app.prefs.travel.toggle()
                show()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "airplane")
                    if !compact { Text("Travel Mode").font(.subheadline) }
                    Circle().fill(app.prefs.travel ? .green : .gray).frame(width: 7, height: 7)
                }
                .padding(.horizontal, 12).frame(height: 38)
            }.glassEffect(.regular.interactive()).accessibilityLabel("Travel Mode").accessibilityValue(
                app.prefs.travel ? "On" : "Off")
            if !player.useVLC {
                Airplay().frame(width: 38, height: 38).glassEffect(.regular, in: .circle)
                if let pip = player.pip {
                    Button {
                        if pip.isPictureInPictureActive {
                            pip.stopPictureInPicture()
                        } else {
                            pip.startPictureInPicture()
                        }
                    } label: {
                        Image(systemName: "pip.enter").frame(width: 38, height: 38)
                    }.glassEffect(.regular, in: .circle)
                }
            }
            Menu {
                Button("Buffer & Downloads", systemImage: "arrow.down.circle") { panel = "Travel Mode" }
                Button("Choose Source", systemImage: "square.3.layers.3d") { panel = "Sources" }
                Button(
                    zoom.fillsScreen ? "Fit to Screen" : "Fill Screen",
                    systemImage: zoom.fillsScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                ) {
                    zoom.fillsScreen.toggle()
                    show()
                }
                Toggle("Landscape Lock", systemImage: "lock.rotation", isOn: $landscapeLock)
                Button("Lock Controls", systemImage: "lock") {
                    locked = true
                    show()
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 34, height: 38)
            }.glassEffect(.regular, in: .circle).accessibilityLabel("More Options")
        }
    }
    var transport: some View {
        HStack(spacing: 53) {
            Button {
                player.skip(-10)
                show()
            } label: {
                Image(systemName: "gobackward.10")
            }
            Button {
                player.toggle()
                show()
            } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 76, height: 76)
            }.glassEffect(.regular.interactive(), in: .circle)
            Button {
                player.skip(10)
                show()
            } label: {
                Image(systemName: "goforward.10")
            }
        }.font(.system(size: 32, weight: .medium))
    }
    func clock(_ time: Double) -> String {
        guard time.isFinite, time >= 0, time < 1e8 else { return "00:00" }
        let n = Int(time)
        return n < 3600
            ? String(format: "%02d:%02d", n / 60, n % 60)
            : String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
    }
    func bottom(_ compact: Bool) -> some View {
        VStack(spacing: 6) {
            Button {
                panel = "Travel Mode"
            } label: {
                Label(
                    bufferText,
                    systemImage: player.source?.url.hasPrefix("file:") == true ? "checkmark.circle" : "cellularbars"
                ).font(.caption)
            }
            HStack {
                Text(clock(scrubbing ? scrub : player.current))
                GeometryReader { g in
                    let length = max(1, player.total)
                    let ratio = min(1, (scrubbing ? scrub : player.current) / length)
                    let width = g.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25)).frame(height: 4)
                        Capsule().fill(.white.opacity(0.64)).frame(
                            width: width * min(1, (player.current + player.buffered) / length), height: 4)
                        Capsule().fill(.red).frame(width: width * ratio, height: 4)
                        Circle().fill(.white).frame(width: 15, height: 15).offset(x: width * ratio - 7)
                    }
                    .animation(reduceMotion || scrubbing ? nil : .easeOut(duration: 0.14), value: player.current)
                    .frame(height: 28).contentShape(Rectangle()).gesture(
                        DragGesture(minimumDistance: 0).onChanged { v in
                            scrubbing = true
                            scrub = min(1, max(0, v.location.x / max(1, width))) * length
                        }.onEnded { _ in
                            player.seek(scrub)
                            scrubbing = false
                            show()
                        }
                    )
                    .overlay(alignment: .topLeading) {
                        if scrubbing, let thumbnail {
                            Image(uiImage: thumbnail).resizable().scaledToFill().frame(width: 126, height: 71)
                                .clipped().clipShape(.rect(cornerRadius: 8)).shadow(radius: 6)
                                .offset(x: max(0, min(width - 126, width * ratio - 63)), y: -84).allowsHitTesting(
                                    false)
                        }
                    }
                    .task(id: scrubbing ? Int(scrub) : (-1)) {
                        guard scrubbing, let asset = player.av.currentItem?.asset else {
                            thumbnail = nil
                            return
                        }
                        do {
                            try await Task.sleep(for: .milliseconds(110))
                            let generator = AVAssetImageGenerator(asset: asset)
                            generator.maximumSize = CGSize(width: 300, height: 170)
                            generator.appliesPreferredTrackTransform = true
                            let image = try await generator.image(
                                at: CMTime(seconds: scrub, preferredTimescale: 600))
                            if !Task.isCancelled { thumbnail = UIImage(cgImage: image.image) }
                        } catch {}
                    }
                    .accessibilityElement().accessibilityLabel("Playback position").accessibilityValue(
                        clock(player.current)
                    ).accessibilityAdjustableAction { dir in
                        player.skip(dir == .increment ? 10 : -10)
                    }
                }.frame(height: 28)
                Text(clock(player.total))
            }.font(.footnote.monospacedDigit())
            HStack {
                Spacer()
                Menu {
                    ForEach([0.5, 0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { v in
                        Button(v.formatted() + "×") { player.setSpeed(v) }
                    }
                } label: {
                    control("Speed " + player.speed.formatted() + "×", "speedometer", compact)
                }
                Spacer()
                if e.show.series {
                    Button {
                        panel = "Episodes"
                    } label: {
                        control("Episodes", "square.3.layers.3d", compact)
                    }
                    Spacer()
                }
                Button {
                    panel = "Audio & Subtitles"
                } label: {
                    control("Audio & Subtitles", "captions.bubble", compact)
                }
                Spacer()
                if let next = player.nextEpisode, !showingNext {
                    Button {
                        player.advance(next)
                    } label: {
                        control("Next Episode", "forward.end", compact)
                    }
                    Spacer()
                }
            }.font(.subheadline.weight(.semibold)).frame(height: 36)
        }
    }
    private var showingNext: Bool {
        if case .next = visiblePrompt { return true }
        return false
    }
    func control(_ title: String, _ icon: String, _ compact: Bool) -> some View {
        HStack {
            Image(systemName: icon).font(.title3)
            if !compact { Text(title) }
        }.accessibilityElement().accessibilityLabel(title)
    }
    var bufferText: String {
        if player.source?.url.hasPrefix("file:") == true { return "Available offline" }
        let s = Int(min(864000, max(0, player.buffered)))
        return (player.relay == nil ? "" : "≈ ") + (s >= 60 ? "\(s/60) min" : "\(s) sec") + " buffered"
    }
    @ViewBuilder var audioSheet: some View {
        Section("Audio") {
            if player.audio.isEmpty { Text("Original audio") }
            ForEach(player.audio) { a in
                ChoiceRow(a.label, player.selectedAudio == a.id) { player.selectAudio(a.id) }
                    .disabled(!a.playable)
            }
        }
        Section("Subtitle mode") {
            ForEach(SubtitlePolicy.modes, id: \.self) { mode in
                ChoiceRow(mode, player.mode == mode && !player.manual) {
                    player.mode = mode
                    player.applyPolicy()
                }
            }
        }
        Section("Remember mode") {
            ChoiceRow("This episode only") { panel = "" }
            if e.show.series {
                ChoiceRow("For this series") {
                    app.prefs.overrides[e.show.id] = player.mode
                    panel = ""
                }
            }
            ChoiceRow("As my default") {
                app.prefs.mode = player.mode
                app.prefs.overrides[e.show.id] = nil
                panel = ""
            }
        }
        Section("Tracks for this video") {
            if player.captions.isEmpty { Text("No subtitle tracks found") }
            ForEach(player.captions) { a in
                ChoiceRow(a.name + (a.forced ? " • Forced" : ""), player.selectedSub == a.id) {
                    player.selectSub(a.id)
                }
            }
            if player.selectedSub >= 100000 || player.useVLC {
                Stepper("Delay \(player.offset,specifier:"%.1f") s", value: $player.offset, in: -30...30, step: 0.1)
                    .onChange(of: player.offset) { _, delay in
                        player.vlc?.currentVideoSubTitleDelay = Int(delay * 1_000_000)
                    }
            }
        }
    }
    @ViewBuilder var travelSheet: some View {
        Section {
            Toggle("Travel Mode", isOn: $app.prefs.travel).tint(.green)
            LabeledContent("Target", value: app.minutes == 181 ? "Entire file" : "\(app.minutes) min")
            Text(bufferText)
            if player.relay != nil {
                LabeledContent(
                    "Cached", value: ByteCountFormatter.string(fromByteCount: player.cachedBytes, countStyle: .file)
                )
                LabeledContent(
                    "Download speed",
                    value: ByteCountFormatter.string(fromByteCount: Int64(player.streamRate), countStyle: .file)
                        + "/s")
                LabeledContent(
                    "Connection",
                    value: app.online ? (app.cellular ? "Mobile or hotspot" : "Wi-Fi or wired") : "Offline")
            }
            LabeledContent("Source", value: player.source?.provider ?? "Loading")
            if let source = player.source, source.quality > 0 { LabeledContent("Quality", value: source.label) }
        } footer: {
            Text(
                player.relay == nil
                    ? "This file uses its player’s native buffer."
                    : "Time is estimated from cached bytes. Variable bitrates can change this estimate.")
        }
        if app.downloaded(e) == nil {
            if player.saving {
                ProgressView("Saving for offline use", value: player.exportProgress)
            } else {
                ChoiceRow(player.savedCache ? "Added to Downloads" : "Save to Downloads") { player.saveOffline() }
                    .disabled(player.savedCache)
            }
        }
    }
}

#if DEBUG
    struct Cinema_Previews: PreviewProvider {
        static var previews: some View {
            Cinema(play: Playback(entry: Entry(show: .tide, ep: Show.tide.first)))
                .environmentObject(Store()).preferredColorScheme(.dark).tint(.white).previewDisplayName("Player")
        }
    }
#endif
