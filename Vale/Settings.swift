import SwiftUI

let languages = [
    "en": "English", "fr": "French", "de": "German", "es": "Spanish", "it": "Italian", "pt": "Portuguese",
    "ja": "Japanese", "zh": "Chinese", "ko": "Korean", "hi": "Hindi",
]
struct Language: View {
    var title: String
    @Binding var code: String
    var body: some View {
        Picker(title, selection: $code) {
            ForEach(languages.keys.sorted(), id: \.self) { Text(languages[$0] ?? $0).tag($0) }
        }
    }
}
struct ChoiceRow: View {
    let label: String
    let checked: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    init(_ label: String, _ checked: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.checked = checked
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Text(label).foregroundStyle(.white).multilineTextAlignment(.leading)
                Spacer()
                if checked { Image(systemName: "checkmark").bold().foregroundStyle(.red) }
            }.padding(.horizontal, 16).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 50).contentShape(Rectangle())
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0.45)
            .listRowInsets(EdgeInsets()).accessibilityAddTraits(checked ? .isSelected : [])
    }
}

struct CaptionsView: View {
    @EnvironmentObject var app: Store
    var body: some View {
        List {
            Art("art0").frame(height: 170).overlay(alignment: .bottom) {
                Text("The boat came back alone.").font(.system(size: app.prefs.subSize, weight: .medium)).padding(
                    .horizontal, 8
                ).padding(.vertical, 3).background(
                    .black.opacity(app.prefs.subBackground ? 0.7 : 0), in: .rect(cornerRadius: 6)
                ).padding(.bottom, 14)
            }.clipShape(.rect(cornerRadius: 15)).listRowInsets(EdgeInsets())
            Section {
                ForEach(SubtitlePolicy.modes, id: \.self) { mode in
                    ChoiceRow(mode, app.prefs.mode == mode) { app.prefs.mode = mode }
                }
            } header: {
                Text("Default mode")
            } footer: {
                Text(explanation)
            }
            Section {
                Language(title: "Language", code: $app.prefs.language)
                Toggle("Find missing forced tracks", isOn: $app.prefs.findSubs).tint(.green)
            } footer: {
                Text("Applies to new films and episodes.")
            }
            Section("Appearance for external subtitles") {
                Toggle("Dark background", isOn: $app.prefs.subBackground).tint(.green)
                Slider(value: $app.prefs.subSize, in: 13...30, step: 1) {
                    Text("Text size")
                } minimumValueLabel: {
                    Text("A").font(.caption)
                } maximumValueLabel: {
                    Text("A").font(.title)
                }
            }
            if !app.prefs.overrides.isEmpty {
                Button("Clear series overrides", role: .destructive) { app.prefs.overrides = [:] }
            }
        }.navigationTitle("Subtitles").navigationBarTitleDisplayMode(.large).tint(.white)
    }
    var explanation: String {
        switch app.prefs.mode {
        case "Off": return "Hide all selectable captions. Burned-in subtitles stay visible."
        case "Automatic":
            return "Show full subtitles for other audio languages, or forced subtitles for your language."
        case "Always On": return "Prefer full subtitles in your selected language."
        default:
            return
                "Show translated dialogue and signs when a forced track is available. Otherwise keep subtitles off."
        }
    }
}
struct PreferencesView: View {
    @AppStorage(PlayerOrientation.preference) private var landscapeLock = false
    @AppStorage("peerDown") var down = 0
    @AppStorage("peerUp") var up = 0
    func bandwidth(_ label: String, _ value: Binding<Int>) -> some View {
        Picker(label, selection: value) {
            ForEach([0, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384], id: \.self) { n in
                Text(n == 0 ? "Unlimited" : String(n) + " KiB/s").tag(n)
            }
        }
    }
    @EnvironmentObject var app: Store
    var body: some View {
        Form {
            Section {
                Toggle("Landscape Lock", systemImage: "lock.rotation", isOn: $landscapeLock).tint(.green)
            } footer: {
                Text(
                    "Play videos in landscape even with Portrait Orientation Lock on. You can also change this in the player’s ••• menu."
                )
            }
            Section {
                Toggle("Travel Mode", isOn: $app.prefs.travel).tint(.green)
                minutes("Travel buffer", $app.prefs.travelMinutes)
                minutes("Wi-Fi buffer", $app.prefs.wifiMinutes)
                minutes("Mobile buffer", $app.prefs.cellMinutes)
                Stepper("Cache limit  \(app.prefs.cacheGB) GB", value: $app.prefs.cacheGB, in: 1...40)
                Picker("Wait before playing", selection: $app.prefs.minBuffer) {
                    ForEach([0, 10, 30, 60, 120], id: \.self) { Text($0 == 0 ? "None" : "\($0)s").tag($0) }
                }
            } header: {
                Text("Buffering")
            } footer: {
                Text(
                    "Prefetches compatible files to temporary storage. Large buffers use mobile data. Live and adaptive streams manage their own buffer."
                )
            }
            Section("Preferred sources") {
                Picker("Type", selection: $app.prefs.preferred) {
                    ForEach(["Automatic", "Direct", "Torrent"], id: \.self) { Text($0) }
                }
                quality("Wi-Fi", $app.prefs.wifi)
                quality("Mobile & Travel", $app.prefs.mobile)
                quality("Download", $app.prefs.offline)
                Language(title: "Audio", code: $app.prefs.audio)
            }
            Section {
                Toggle("Peer-to-peer playback", isOn: $app.prefs.peerAllowed).tint(.green).onChange(
                    of: app.prefs.peerAllowed
                ) {
                    _, enabled in
                    if !enabled { Task { await Torrent.shared.stop() } }
                }
                if app.prefs.peerAllowed {
                    bandwidth("Download limit", $down)
                    bandwidth("Upload limit", $up)
                    Text("Limits apply when opening a torrent.").font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                Text(
                    "Starts the embedded torrent engine on demand. Other peers can see your IP address. Uploads and downloads can use mobile data. Use only content you’re authorised to share."
                )
            }
            Section {
                Toggle("Use IntroDB", isOn: $app.prefs.episodeOptions.useIntroDB)
                Toggle("Automatically skip intros", isOn: $app.prefs.episodeOptions.skipIntro)
                Toggle("Automatically skip recaps", isOn: $app.prefs.episodeOptions.skipRecap)
                Toggle("Play next episode", isOn: $app.prefs.autoNext)
                if app.prefs.autoNext {
                    Stepper("Countdown  \(app.prefs.episodeOptions.countdown) sec",
                            value: $app.prefs.episodeOptions.countdown, in: 3...15)
                }
            } header: {
                Text("Episode controls")
            } footer: {
                Text("IntroDB receives the series IMDb ID, season and episode when you play or download. Available timings are saved with downloads. Choose Watch Credits to cancel autoplay for that episode.")
            }.tint(.green)
            Section { NavigationLink("Subtitles") { CaptionsView() } }
        }.navigationTitle("Playback").tint(.white)
    }
    func quality(_ label: String, _ q: Binding<Int>) -> some View {
        Picker(label, selection: q) {
            ForEach([0, 2160, 1080, 720, 480], id: \.self) { Text($0 == 0 ? "Highest" : "\($0)p").tag($0) }
        }
    }
    func minutes(_ label: String, _ value: Binding<Int>) -> some View {
        Stepper(
            label + "  " + (value.wrappedValue == 181 ? "Entire file" : "\(value.wrappedValue) min"), value: value,
            in: 1...181
        )
        .contextMenu {
            ForEach([2, 5, 15, 30, 45, 60, 181], id: \.self) { n in
                Button(n == 181 ? "Entire file" : "\(n) min") { value.wrappedValue = n }
            }
        }
    }
}
struct AddonsView: View {
    @EnvironmentObject var app: Store
    @State var install = false
    @State var importing = false
    var body: some View {
        List {
            Button {
                install = true
            } label: {
                Action("Install from URL", "plus")
            }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Button {
                importing = true
            } label: {
                Action("Import from Stremio", "square.and.arrow.down")
            }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section("Installed") {
                ForEach($app.prefs.addons) { $a in
                    AddonRow(a: $a)
                }.onDelete { app.prefs.addons.remove(atOffsets: $0) }.onMove {
                    app.prefs.addons.move(fromOffsets: $0, toOffset: $1)
                }
            }
            Section("Preferences") {
                NavigationLink {
                    CatalogOrder()
                } label: {
                    Label("Catalogue Order", systemImage: "arrow.up.arrow.down")
                }
                NavigationLink {
                    PreferencesView()
                } label: {
                    Label("Preferred Sources", systemImage: "square.3.layers.3d")
                }
            }
            Button("Restore built-in catalogues") {
                app.prefs.addons = (Addon.defaults + app.prefs.addons).unique()
            }
        }
        .navigationTitle("Add-ons").navigationBarTitleDisplayMode(.large).toolbar { EditButton() }
        .sheet(isPresented: $install) { LinkForm(initial: "") }
        .sheet(isPresented: $importing) { StremioImportSheet().preferredColorScheme(.dark) }
        .onChange(of: app.prefs.addons) { _, _ in Task { await app.refresh() } }
        .onChange(of: app.prefs.hidden) { _, _ in Task { await app.refresh() } }
    }
}
struct CatalogOrder: View {
    @EnvironmentObject var app: Store
    var body: some View {
        List {
            ForEach($app.prefs.addons) { $a in
                Section(a.name) {
                    ForEach(a.catalogs) { c in Text(c.name + " • " + c.type) }.onMove {
                        a.catalogs.move(fromOffsets: $0, toOffset: $1)
                    }
                }
            }.onMove { app.prefs.addons.move(fromOffsets: $0, toOffset: $1) }
        }.environment(\.editMode, .constant(.active)).navigationTitle("Catalogue Order")
    }
}
struct Downloads: View {
    @EnvironmentObject var app: Store
    @State var edit = false
    var shows: [Show] { app.prefs.downloads.map(\.entry.show).unique() }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                if app.prefs.wifiOnly && app.cellular {
                    Label("Waiting for Wi-Fi", systemImage: "wifi.slash").foregroundStyle(.secondary)
                }
                if shows.isEmpty {
                    ContentUnavailableView(
                        "No downloads yet", systemImage: "arrow.down.circle",
                        description: Text("Open a film or series and tap Download."))
                }
                ForEach(shows) { s in
                    let list = app.prefs.downloads.filter { $0.entry.show.id == s.id }
                    if s.series {
                        NavigationLink(value: s) {
                            Art(s.background.or(s.poster), s.name).frame(height: 110).overlay(
                                LinearGradient(
                                    colors: [.black.opacity(0.85), .clear], startPoint: .leading,
                                    endPoint: .trailing)
                            )
                            .overlay(alignment: .leading) {
                                VStack(alignment: .leading) {
                                    Text(s.name).font(.title.bold())
                                    Text("\(list.filter(\.ready).count) episodes ready").font(.footnote)
                                }.padding()
                            }
                            .clipShape(.rect(cornerRadius: 15))
                        }
                    }
                    ForEach(list) { d in row(d) }
                }
                Text("Smart Downloads").font(.title2.bold()).padding(.top, 8)
                VStack {
                    Stepper("Keep next  \(app.prefs.keep) episodes", value: $app.prefs.keep, in: 0...5)
                    Divider()
                    Toggle("Wi-Fi only", isOn: $app.prefs.wifiOnly).onChange(of: app.prefs.wifiOnly) { _, enabled in
                        if enabled && app.cellular { app.transfers.enforceWiFi() } else { app.transfers.pump() }
                    }
                    Divider()
                    Toggle("Remove watched episodes", isOn: $app.prefs.removeWatched)
                }.padding().background(Color(white: 0.105), in: .rect(cornerRadius: 15)).tint(.green)
                if let info = try? Disk.folder.resourceValues(forKeys: [
                    .volumeAvailableCapacityKey, .volumeTotalCapacityKey,
                ]), let free = info.volumeAvailableCapacity, let total = info.volumeTotalCapacity, total > 0 {
                    HStack {
                        Text("Device storage").bold()
                        Spacer()
                        Text(bytes(Int64(free)) + " free").font(.footnote)
                    }
                    ProgressView(value: Double(max(0, total - free)) / Double(total)).tint(.red)
                }
            }.padding(17)
        }.navigationTitle("Downloads").navigationBarTitleDisplayMode(.large).toolbar {
            Button(edit ? "Done" : "Edit") { edit.toggle() }
        }
    }
    func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    private func statusText(_ download: Download) -> String {
        if download.ready {
            return [download.entry.ep.duration, bytes(download.bytes)].filter { !$0.isEmpty }.joined(
                separator: " • ")
        }
        if let failure = download.failure { return failure }
        let percent = download.progress.formatted(.percent.precision(.fractionLength(0)))
        return download.state + " • " + percent
    }
    func row(_ d: Download) -> some View {
        HStack(spacing: 12) {
            Button {
                if d.ready { app.play(d.entry) }
            } label: {
                Art(d.entry.ep.image.or(d.entry.show.background).or(d.entry.show.poster)).frame(
                    width: 119, height: 76
                ).clipShape(.rect(cornerRadius: 8))
                    .overlay {
                        if d.ready { Image(systemName: "play.fill").padding(7).glassEffect(.regular, in: .circle) }
                    }
                VStack(alignment: .leading, spacing: 5) {
                    Text((d.entry.ep.number > 0 ? "\(d.entry.ep.number). " : "") + d.entry.ep.name).font(
                        .subheadline.bold()
                    ).multilineTextAlignment(.leading).lineLimit(2)
                    Text(statusText(d)).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    if !d.ready { ProgressView(value: d.progress).tint(.red) }
                }
            }
            Spacer()
            if edit {
                Button {
                    app.transfers.remove(d)
                } label: {
                    Image(systemName: "trash").foregroundStyle(.red)
                }
            } else if d.ready {
                Image(systemName: "checkmark.circle").font(.title2)
            } else {
                let paused = ["Paused", "Failed"].contains(d.state)
                Button {
                    if paused { app.transfers.resume(d) } else { app.transfers.pause(d) }
                } label: {
                    Image(systemName: paused ? "arrow.clockwise.circle" : "pause.circle").font(.title2)
                }
            }
        }.contextMenu { Button("Delete Download", role: .destructive) { app.transfers.remove(d) } }
    }
}

struct AddonRow: View {
    @Binding var a: Addon
    @EnvironmentObject var app: Store
    var body: some View {
        NavigationLink {
            Form {
                Section {
                    Toggle("Enabled", isOn: $a.enabled)
                    Text(a.manifest.web?.host ?? "")
                }
                if !a.catalogs.isEmpty {
                    Section("Catalogues") {
                        ForEach(a.catalogs) { c in
                            let id = a.id + c.id
                            Toggle(
                                c.name + " • " + c.type,
                                isOn: Binding(
                                    get: { !app.prefs.hidden.contains(id) },
                                    set: { visible in
                                        if visible {
                                            app.prefs.hidden.removeAll { $0 == id }
                                        } else {
                                            app.prefs.hidden.append(id)
                                        }
                                    }))
                        }
                    }
                }
                if let u = a.manifest.web?.deletingLastPathComponent().appending(path: "configure") {
                    Link("Open configuration page", destination: u).tint(.white)
                }
            }.tint(.green).navigationTitle(a.name)
        } label: {
            HStack(spacing: 12) {
                let captions = a.resources.contains("subtitles")
                let streams = a.resources.contains("stream")
                Image(systemName: captions ? "captions.bubble" : streams ? "square.3.layers.3d" : "film").font(
                    .title2
                )
                .frame(width: 46, height: 46).background(
                    (captions ? Color.gray : streams ? .orange : .red).gradient, in: .rect(cornerRadius: 12))
                VStack(alignment: .leading) {
                    Text(a.name).bold()
                    Text(a.enabled ? a.resources.joined(separator: " • ") : "Disabled").font(.caption)
                        .foregroundStyle(.secondary)
                }
            }.padding(.vertical, 3)
        }
    }
}

#if DEBUG
    struct Preferences_Previews: PreviewProvider {
        static var previews: some View {
            Group {
                NavigationStack { CaptionsView() }.previewDisplayName("Forced Only")
                NavigationStack { AddonsView() }.previewDisplayName("Add-ons")
                NavigationStack { Downloads() }.previewDisplayName("Downloads")
            }.environmentObject(Store()).preferredColorScheme(.dark).tint(.white)
        }
    }
#endif
