import SwiftUI

// Own both colours. A system focus material can otherwise turn a white label white on white.
struct TVRowStyle: ButtonStyle {
    var selected = false
    @Environment(\.isFocused) private var focused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 34, weight: focused || selected ? .semibold : .medium))
            .lineLimit(1).minimumScaleFactor(0.82)
            .padding(.horizontal, 34)
            .frame(maxWidth: .infinity, minHeight: 94, alignment: .leading)
            .foregroundStyle(focused ? Color.black : .white)
            .background(
                focused ? Color.white : Color(white: selected ? 0.24 : 0.115),
                in: .rect(cornerRadius: 22)
            )
            .overlay {
                if selected && !focused {
                    RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.6), lineWidth: 2)
                }
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct TVChoices<Value: Hashable>: View {
    let title: String
    let subtitle: String
    let values: [Value]
    let current: Value
    let name: (Value) -> String
    let select: (Value) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Value?
    var body: some View {
        HStack(spacing: 95) {
            VStack(alignment: .leading, spacing: 22) {
                Text(title).font(.system(size: 68, weight: .bold)).lineLimit(3).minimumScaleFactor(0.6)
                Text(subtitle).font(.system(size: 37, weight: .medium)).foregroundStyle(Color(white: 0.83))
            }.frame(width: 650, alignment: .leading)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 14) {
                        ForEach(values, id: \.self) { v in
                            Button {
                                select(v)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(name(v))
                                    Spacer()
                                    if v == current { Image(systemName: "checkmark") }
                                }
                            }
                            .buttonStyle(TVRowStyle(selected: v == current)).focusEffectDisabled()
                            .accessibilityAddTraits(v == current ? .isSelected : [])
                            .id(v).focused($focus, equals: v)
                        }
                    }.padding(.vertical, 56)
                }.scrollIndicators(.hidden)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0), .init(color: .white, location: 0.055),
                                .init(color: .white, location: 0.945), .init(color: .clear, location: 1),
                            ], startPoint: .top, endPoint: .bottom)
                    }
                    .task {
                        reader.scrollTo(current, anchor: .center)
                        await Task.yield()
                        focus = values.contains(current) ? current : values.first
                    }
            }
        }
        .padding(.horizontal, 90)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.025).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onExitCommand { dismiss() }
    }
}

struct TVValueRow<Value: Hashable>: View {
    let label: String
    let values: [Value]
    @Binding var value: Value
    let name: (Value) -> String
    @State private var choosing = false
    var body: some View {
        Button {
            choosing = true
        } label: {
            HStack(spacing: 25) {
                Text(label)
                Spacer()
                Text(name(value))
                Image(systemName: "chevron.right").font(.system(size: 25, weight: .semibold))
            }
        }.buttonStyle(TVRowStyle()).focusEffectDisabled()
            .fullScreenCover(isPresented: $choosing) {
                TVChoices(title: label, subtitle: "Select an option", values: values, current: value, name: name) {
                    value = $0
                }
            }
    }
}

struct TVSwitchRow: View {
    let title: String
    @Binding var isOn: Bool
    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 20) {
                Text(title)
                Spacer()
                Text(isOn ? "On" : "Off")
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            }
        }.buttonStyle(TVRowStyle()).focusEffectDisabled()
    }
}

enum TVLanguages {
    static let all = ["en", "es", "fr", "de", "it", "pt", "ja", "ko", "zh", "hi"]
    static func name(_ tag: String) -> String { Locale.current.localizedString(forLanguageCode: tag) ?? tag }
}

private enum TVSection: String, CaseIterable {
    case general = "General"
    case playback = "Playback"
    case language = "Audio & Subtitles"
    case episodes = "Episodes"
    case torrents = "Torrents"
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .playback: "play.rectangle"
        case .language: "captions.bubble"
        case .episodes: "rectangle.stack"
        case .torrents: "arrow.down.circle"
        }
    }
}

struct TVSettings: View {
    @EnvironmentObject var app: TVLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var section = TVSection.general
    @FocusState private var sidebar: TVSection?
    @FocusState private var firstRow: Bool
    @State private var address = ""
    @State private var serverError = ""
    private func toggle(_ title: String, _ state: Binding<Bool>) -> some View {
        TVSwitchRow(title: title, isOn: state)
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 29, weight: .regular)).lineSpacing(5).fixedSize(
            horizontal: false, vertical: true
        )
        .foregroundStyle(Color(white: 0.85)).padding(.horizontal, 12).padding(.top, 14)
    }
    var body: some View {
        HStack(alignment: .top, spacing: 96) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Settings").font(.system(size: 72, weight: .bold)).frame(height: 102).padding(.bottom, 24)
                ForEach(TVSection.allCases, id: \.self) { page in
                    Button {
                        section = page
                        firstRow = true
                    } label: {
                        HStack(spacing: 24) {
                            Image(systemName: page.icon).frame(width: 44)
                            Text(page.rawValue)
                            Spacer()
                            if page == section {
                                Image(systemName: "chevron.right").font(.system(size: 25, weight: .bold))
                            }
                        }
                    }.buttonStyle(TVRowStyle(selected: page == section)).focusEffectDisabled()
                        .focused($sidebar, equals: page)
                }
                Button {
                    dismiss()
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(TVPill()).padding(.top, 35)
                Spacer()
                let info = Bundle.main.infoDictionary
                Text(
                    "Vale TV   •   \(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
                )
                .font(.system(size: 27, weight: .medium)).foregroundStyle(Color(white: 0.8))
            }.frame(width: 530).focusSection()
            VStack(alignment: .leading, spacing: 0) {
                Text(section.rawValue).font(.system(size: 51, weight: .bold)).frame(height: 102)
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        pane
                    }.padding(.top, 38).padding(.bottom, 45)
                }.id(section).scrollIndicators(.hidden).focusSection()
            }
        }
        .padding(.horizontal, 62).padding(.vertical, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            LinearGradient(
                colors: [Color(white: 0.08), .black], startPoint: .topLeading, endPoint: .bottomTrailing
            ).ignoresSafeArea()
        )
        .onChange(of: sidebar) { if let sidebar { section = sidebar } }
        .onAppear { address = app.profile.server }
    }

    @ViewBuilder private var pane: some View {
        switch section {
        case .general:
            Button {
                app.chooseProfile()
            } label: {
                HStack(spacing: 22) {
                    Text("Profiles")
                    Spacer()
                    Text(app.member.name)
                    TVAvatarArt(icon: app.member.avatar).frame(width: 54).clipShape(.rect(cornerRadius: 10))
                    Image(systemName: "chevron.right")
                }
            }.buttonStyle(TVRowStyle()).focusEffectDisabled().focused($firstRow)
            NavigationLink {
                TVAddons().environmentObject(app)
            } label: {
                HStack {
                    Text("Add-ons")
                    Spacer()
                    Text("\(app.profile.addons.count) installed")
                    Image(systemName: "chevron.right")
                }
            }.buttonStyle(TVRowStyle()).focusEffectDisabled()
            if !app.kids && app.watch.anyAvailable {
                NavigationLink {
                    TVAccounts().environmentObject(app)
                } label: {
                    HStack {
                        Text(app.watch.accountsTitle)
                        Spacer()
                        Text(app.watch.lists.map(\.service.name).joined(separator: ", ").or("Not connected"))
                        Image(systemName: "chevron.right")
                    }
                }.buttonStyle(TVRowStyle()).focusEffectDisabled()
            }
            if ProgressCloud.configured && app.member.id == TVRoster.mainID {
                toggle("Sync watch history with iCloud", $app.profile.sync)
                    .onChange(of: app.profile.sync) { app.sync() }
            }
            note("Add a stream provider to watch titles from your catalogues. All profiles on this Apple TV share add-ons.")
        case .playback:
            TVValueRow(
                label: "Maximum quality", values: [0, 2160, 1080, 720, 480], value: $app.profile.quality,
                name: { $0 == 0 ? "Highest" : String($0) + "p" }
            ).focused($firstRow)
            TVValueRow(
                label: "Buffer ahead", values: [2, 5, 15, 30, 45, 60], value: $app.profile.buffer,
                name: { String($0) + " minutes" })
            note(
                "Buffering uses temporary space on your Apple TV. The amount available depends on the source and your connection."
            )
            note("These settings apply to every profile.")
        case .language:
            TVValueRow(label: "Audio language", values: TVLanguages.all, value: $app.profile.audio, name: TVLanguages.name)
                .focused($firstRow)
            TVValueRow(label: "Subtitle language", values: TVLanguages.all, value: $app.profile.language, name: TVLanguages.name)
            TVValueRow(label: "Subtitle mode", values: SubtitlePolicy.modes, value: $app.profile.mode, name: { $0 })
            toggle("Look for subtitles in add-ons", $app.profile.captions)
            note("Forced Only shows subtitles for dialogue marked as forced, when the source supplies them.")
            note("These settings apply only to \(app.member.name).")
        case .episodes:
            toggle("Use IntroDB", $app.profile.options.useIntroDB).focused($firstRow)
            toggle("Automatically skip intros", $app.profile.options.skipIntro)
            toggle("Automatically skip recaps", $app.profile.options.skipRecap)
            toggle("Play next episode", $app.profile.autoplay)
            if app.profile.autoplay {
                TVValueRow(
                    label: "Countdown", values: Array(3...15), value: $app.profile.options.countdown,
                    name: { String($0) + " seconds" })
            }
            note(
                "IntroDB receives the series IMDb ID, season and episode number to find timings. Choose Watch Credits to cancel autoplay for one episode."
            )
            note("These settings apply only to \(app.member.name).")
        case .torrents:
            TVValueRow(
                label: "Torrent playback", values: [.ask, .local, .remote, .off],
                value: Binding(get: { app.profile.route }, set: { app.profile.torrentMode = $0 }),
                name: { $0.title }
            )
            .focused($firstRow)
            if app.profile.route == .remote {
                TextField("TorrServer address", text: $address).textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save server") {
                    do {
                        app.profile.server = try TVServer.endpoint(address).absoluteString
                        serverError = "Server saved"
                    } catch { serverError = error.localizedDescription }
                }.buttonStyle(TVRowStyle()).focusEffectDisabled()
                if !app.profile.server.isEmpty {
                    Button("Disconnect") {
                        app.profile.server = ""
                        app.profile.torrentMode = .ask
                        address = ""
                        serverError = ""
                    }.buttonStyle(TVRowStyle()).focusEffectDisabled()
                }
                if !serverError.isEmpty { note(serverError) }
                note(
                    "Enter an HTTPS or private network address. Your TorrServer receives magnet links and manages peer connections."
                )
            } else if app.profile.route == .off {
                note(
                    "Only direct sources will play. Select This Apple TV to stream torrents here, or TorrServer to use a separate server."
                )
            } else {
                note(
                    "This Apple TV streams directly from peers. Other peers can see your IP address and may receive pieces from you while you watch. Only stream media you have permission to share."
                )
                note(
                    "Select a torrent in Sources or use Open Magnet in Library. Exiting playback closes the connection and removes temporary files."
                )
            }
            note("These settings apply to every profile.")
        }
    }
}

struct TVAddons: View {
    @EnvironmentObject var app: TVLibrary
    @State private var link = ""
    @State private var installing = false
    @State private var message = ""
    @State private var remove: Addon?
    @State private var importing = false
    var body: some View {
        List {
            Section {
                Button("Import from Stremio") { importing = true }
            } footer: {
                Text("Sign in with your phone to copy the add-ons from your Stremio account.")
            }
            Section {
                TextField("HTTPS or stremio:// manifest URL", text: $link)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(installing ? "Checking…" : "Install Add-on") {
                    installing = true
                    message = ""
                    Task {
                        defer { installing = false }
                        do {
                            let addon = try await Addon.install(link)
                            guard !app.profile.addons.contains(where: { $0.id == addon.id }) else {
                                message = "Already installed."
                                return
                            }
                            app.profile.addons.append(addon)
                            message = "Installed \(addon.name)"
                            link = ""
                            await app.update()
                        } catch { message = "Check that this is a working manifest.json URL." }
                    }
                }.disabled(link.clean.isEmpty || installing)
                if !message.isEmpty { Text(message) }
            } footer: {
                Text(
                    "You can paste a link from your iPhone using the Apple TV keyboard. Only install providers you trust. Links may contain private tokens."
                )
            }
            Section("Installed") {
                ForEach($app.profile.addons) { $addon in
                    NavigationLink {
                        List {
                            Toggle("Enabled", isOn: $addon.enabled)
                            Text(addon.profileOnly == true ? "Only for \(app.member.name)" : "Shared on this Apple TV")
                            Text(addon.resources.joined(separator: "  •  "))
                            if !addon.catalogs.isEmpty {
                                Text("Rows below are shown or hidden for \(app.member.name) only.")
                            }
                            ForEach(addon.catalogs) { catalog in
                                let key = addon.id + catalog.id
                                Toggle(
                                    catalog.name,
                                    isOn: Binding(
                                        get: { !app.profile.hidden.contains(key) },
                                        set: { enabled in
                                            app.profile.hidden.removeAll { $0 == key }
                                            if !enabled { app.profile.hidden.append(key) }
                                        }))
                            }
                        }.navigationTitle(addon.name)
                    } label: {
                        HStack {
                            Text(addon.name)
                            Spacer()
                            Text(addon.enabled ? "On" : "Off")
                        }
                    }.contextMenu {
                        Button("Remove Add-on", role: .destructive) { remove = addon }
                    }
                }
                Button("Restore missing defaults") {
                    for addon in Addon.defaults where !app.profile.addons.contains(where: { $0.id == addon.id }) {
                        app.profile.addons.append(addon)
                    }
                }
            }
        }
        .navigationTitle("Add-ons")
        .fullScreenCover(isPresented: $importing) { TVStremioImport() }
        .alert(item: $remove) { item in
            Alert(
                title: Text("Remove \(item.name)?"),
                primaryButton: .destructive(Text("Remove")) {
                    app.profile.addons.removeAll { $0.id == item.id }
                    app.profile.hidden.removeAll { $0.hasPrefix(item.id) }
                }, secondaryButton: .cancel())
        }
    }
}
