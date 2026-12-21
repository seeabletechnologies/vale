import AVKit
import SwiftUI
import UniformTypeIdentifiers

struct SearchView: View {
    @EnvironmentObject var app: Store
    let focus: FocusState<Bool>.Binding
    @State private var query = ""
    @State private var results = [Show]()
    @State private var resultQuery = ""
    @State private var pending = false
    @State private var kind = "All"

    private var found: [Show] {
        guard resultQuery == query.clean else { return [] }
        return results.filter { kind == "All" || $0.series == (kind == "Series") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if query.isEmpty && !focus.wrappedValue {
                Text("Search").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            }
            searchField
            if !query.clean.isEmpty {
                Picker("Type", selection: $kind) {
                    ForEach(["All", "Series", "Films"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
            }
            ScrollView {
                if query.clean.isEmpty {
                    suggestions
                } else {
                    let matches = found
                    if matches.isEmpty {
                        if pending || resultQuery != query.clean {
                            ProgressView().padding()
                        } else {
                            ContentUnavailableView.search(text: query.clean)
                        }
                    }
                    GridPosters(shows: matches).id(query.clean)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .id(query.clean.isEmpty ? "" : query.clean + "|" + kind)
        }
        .padding(.horizontal, 15).padding(.top, 8)
        .toolbar(.hidden, for: .navigationBar)
        .onDisappear {
            focus.wrappedValue = false
            remember()
        }
        .task(id: query.clean) { await search(query.clean) }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField("Titles, people, genres or year", text: $query)
                    .focused(focus).submitLabel(.search)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit { remember(); focus.wrappedValue = false }
                    .accessibilityIdentifier("titleSearch")
                if !query.isEmpty {
                    Button {
                        query = ""
                        focus.wrappedValue = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 36, height: 44)
                    }.accessibilityLabel("Clear search")
                }
            }
            .padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 44)
            .glassEffect(.regular, in: .capsule)
            if focus.wrappedValue {
                Button {
                    remember()
                    focus.wrappedValue = false
                    query = ""
                } label: {
                    Image(systemName: "xmark").font(.title3).frame(width: 44, height: 44)
                }.glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Cancel search")
            }
        }
    }

    private var suggestions: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            if !app.prefs.recent.isEmpty {
                HStack {
                    Text("Recent").font(.title3.bold())
                    Spacer()
                    Button("Clear") { app.prefs.recent = [] }
                }
                ForEach(app.prefs.recent, id: \.self) { recent in
                    Button {
                        focus.wrappedValue = false
                        query = recent
                    } label: {
                        Label(recent, systemImage: "clock.arrow.circlepath")
                    }
                }
            }
            Text("Top Searches").font(.title2.bold())
            ForEach(Discovery.popular(app.titles).prefix(14)) { s in
                NavigationLink(value: s) {
                    HStack {
                        Art(s.background.or(s.poster), s.name).frame(width: 126, height: 74)
                            .clipShape(.rect(cornerRadius: 7))
                        Text(s.name).font(.subheadline.bold()).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                }.accessibilityLabel(s.name)
            }
        }.padding(.top, 5)
    }

    private func search(_ text: String) async {
        resultQuery = text
        pending = !text.isEmpty
        guard !text.isEmpty else { results = []; return }
        let local = app.titles
        let addons = app.prefs.addons
        results = Discovery.search(text, local: local, shelves: [])
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        let shelves = await API.shelves(addons, query: text)
        guard !Task.isCancelled, query.clean == text else { return }
        let ranked = Discovery.search(text, local: local, shelves: shelves)
        results = ranked
        pending = false
        let enriched = await API.searchDetails(ranked, shelves: shelves, addons: addons)
        guard !Task.isCancelled, query.clean == text, !enriched.isEmpty else { return }
        results = Discovery.search(text, local: local, shelves: shelves, enriched: enriched)
    }

    private func remember() {
        if !query.clean.isEmpty {
            app.prefs.recent = Array(([query.clean] + app.prefs.recent.filter { $0 != query.clean }).prefix(8))
        }
    }
}

struct Discover: View {
    @EnvironmentObject var app: Store
    @State var current: String?
    var body: some View {
        let choices = Array((app.shelves.flatMap(\.shows) + Show.samples).unique().prefix(45))
        // The artwork fills the viewport behind the glass. Only the actions respect the tab bar.
        GeometryReader { layout in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(choices) { s in
                        Spotlight(item: s, active: current == s.id, bottomInset: layout.safeAreaInsets.bottom)
                            .containerRelativeFrame([.horizontal, .vertical])
                            .clipped().id(s.id)
                    }
                }.scrollTargetLayout()
            }
            .scrollIndicators(.hidden).scrollTargetBehavior(.paging).scrollPosition(id: $current)
            .contentMargins(.vertical, 0, for: .scrollContent)
            .ignoresSafeArea(.container, edges: .vertical)
        }.background(.black).toolbar(.hidden, for: .navigationBar)
    }
}
struct Spotlight: View {
    @EnvironmentObject var app: Store
    let item: Show
    let active: Bool
    let bottomInset: CGFloat
    @State var detail: Show?
    @State var player: AVPlayer?
    var body: some View {
        let s = detail ?? item
        FeatureArtwork(show: s) { art, title in
            ZStack(alignment: .bottomLeading) {
                art
                if let player { VideoPlayer(player: player).allowsHitTesting(false) }
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.32), .init(color: .black.opacity(0.68), location: 0.71),
                        .init(color: .black, location: 0.98),
                    ], startPoint: .top, endPoint: .bottom
                ).allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 14) {
                    if player != nil { Wordmark(show: s) } else { title }
                    Text(s.summary).lineLimit(4).font(.subheadline)
                    HStack {
                        NavigationLink(value: s) { Action("Details", "info.circle") }
                        Save(show: s)
                    }
                    if let url = s.trailer.web {
                        Link(destination: url) {
                            Label("Watch trailer", systemImage: "play.rectangle").font(.subheadline.bold())
                        }
                    }
                }.padding(20).padding(.bottom, bottomInset)
            }
        }
        .task(id: active) {
            player?.pause()
            player = nil
            if active {
                let full = await API.details(item, app.prefs.addons)
                if Task.isCancelled { return }
                detail = full
                if app.prefs.autoplayTrailers, let url = full.trailer.web,
                    ["mp4", "m3u8", "mov"].contains(url.pathExtension)
                {
                    let p = AVPlayer(url: url)
                    p.isMuted = true
                    player = p
                    p.play()
                }
            }
        }.onDisappear { player?.pause() }
    }
}
struct Upcoming: View {
    @EnvironmentObject var app: Store
    var body: some View {
        List {
            let future = (app.prefs.saved + app.prefs.history.map(\.entry.show)).unique().flatMap { s in
                s.episodes.filter { !$0.available }.map { Entry(show: s, ep: $0) }
            }.sorted { $0.ep.release < $1.ep.release }
            if !future.isEmpty {
                Section("Coming soon") {
                    ForEach(future) { e in
                        NavigationLink(value: e.show) {
                            VStack(alignment: .leading) {
                                Text(e.show.name)
                                Text(String(e.ep.release.prefix(10)) + " • " + e.ep.label).font(.caption)
                            }
                        }
                    }
                }
            }
            Section("New arrivals") {
                ForEach(Array(app.shelves.filter { $0.name.hasPrefix("New") }.flatMap(\.shows).unique().prefix(40)))
                { s in NavigationLink(value: s) { Text(s.name) } }
            }
        }.navigationTitle("New & Hot")
    }
}
struct MyList: View {
    @EnvironmentObject var app: Store
    var body: some View {
        let lists = app.watch.rows.filter { !$0.items.isEmpty }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Name each list once a Trakt or Simkl list sits alongside the one kept in Vale.
                if !app.prefs.saved.isEmpty && !lists.isEmpty { Text("Saved in Vale").font(.title3.bold()) }
                GridPosters(shows: app.prefs.saved)
                ForEach(lists) { list in
                    Text(list.name).font(.title3.bold()).padding(.top, 10)
                    GridPosters(shows: list.items)
                }
            }.padding()
        }
        .navigationTitle("My List")
        .refreshable { if let problem = await app.watch.sync(force: true) { app.message = problem } }
        .task { app.syncWatchlists() }
        .overlay {
            if app.prefs.saved.isEmpty && lists.isEmpty {
                ContentUnavailableView(
                    "Your list is empty", systemImage: "bookmark",
                    description: Text("Tap + My List on a film or series to save it here."))
            }
        }
    }
}
struct Library: View {
    @EnvironmentObject var app: Store
    @State var link = false
    @State var files = false
    var body: some View {
        List {
            Section {
                NavigationLink(value: Route.downloads) {
                    Label("Downloads", systemImage: "arrow.down.circle")
                }
                NavigationLink(value: Route.myList) {
                    Label("My List", systemImage: "bookmark")
                }
                NavigationLink {
                    List {
                        ForEach(app.prefs.history) { h in
                            Button {
                                app.play(h.entry)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(h.entry.show.name)
                                    Text(h.entry.ep.label).font(.caption).foregroundStyle(.secondary)
                                    ProgressView(value: h.fraction).tint(.red)
                                }
                            }
                        }.onDelete { app.prefs.history.remove(atOffsets: $0) }
                    }.navigationTitle("Watch History")
                } label: {
                    Label("Watch History", systemImage: "clock.arrow.circlepath")
                }
                NavigationLink(value: Route.upcoming) {
                    Label("New & Hot", systemImage: "bell")
                }
            }
            Section {
                NavigationLink {
                    AddonsView()
                } label: {
                    Label("Add-ons", systemImage: "puzzlepiece.extension")
                }
                NavigationLink {
                    PreferencesView()
                } label: {
                    Label("Playback", systemImage: "play.circle")
                }
                NavigationLink {
                    CaptionsView()
                } label: {
                    Label("Subtitles", systemImage: "captions.bubble")
                }
                if app.watch.anyAvailable {
                    NavigationLink {
                        WatchAccounts()
                    } label: {
                        Label(app.watch.accountsTitle, systemImage: "checklist")
                    }
                }
            }
            Section("My media") {
                Button {
                    link = true
                } label: {
                    Label("Open URL or magnet", systemImage: "link")
                }
                Button {
                    files = true
                } label: {
                    Label("Import video", systemImage: "folder")
                }
                ForEach(app.prefs.imports) { s in NavigationLink(value: s) { Text(s.name).lineLimit(2) } }.onDelete
                { app.prefs.imports.remove(atOffsets: $0) }
            }
            if ProgressCloud.configured {
                Section {
                    Toggle(
                        "Sync progress with iCloud",
                        isOn: Binding(
                            get: { app.prefs.syncProgress == true },
                            set: { on in
                                app.prefs.syncProgress = on
                                if on { app.sync() }
                            })
                    ).tint(.green)
                    if app.prefs.syncProgress == true { Button("Sync now") { app.sync() } }
                } footer: {
                    Text(
                        "Saves recent catalogue titles and playback positions to your private iCloud database. Personal URLs, add-ons and downloads stay on this device."
                    )
                }
            }
            Section("Home") {
                Toggle("Autoplay direct trailers", isOn: $app.prefs.autoplayTrailers)
            }.tint(.green)
        }.navigationTitle("Library")
            .sheet(isPresented: $link) { LinkForm(initial: "", install: false) }
            .fileImporter(isPresented: $files, allowedContentTypes: [.movie, .video, .data]) { result in
                do { try app.local(result.get()) } catch { app.message = error.localizedDescription }
            }
    }
}
struct LinkForm: View {
    @EnvironmentObject var app: Store
    @Environment(\.dismiss) var close
    var initial: String
    var install = true
    @State var text = ""
    @State var status = ""
    @State var busy = false
    var adding: Bool { install && !text.hasPrefix("magnet:") }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        adding ? "https://…/manifest.json" : "HTTPS or magnet link", text: $text, axis: .vertical
                    ).lineLimit(1...5).autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(
                        .URL)
                    PasteButton(payloadType: String.self) { items in text = items.first ?? "" }
                } footer: {
                    Text(
                        adding
                            ? "Only install add-ons you trust. They can receive searches, title IDs and your IP address."
                            : "Videos you add appear under My media.")
                }
                if !status.isEmpty { Text(status).foregroundStyle(.red) }
                if busy { ProgressView() }
            }.navigationTitle(adding ? "Install Add-on" : "Add Video")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(adding ? "Install" : "Add") {
                            busy = true
                            Task {
                                defer { busy = false }
                                do {
                                    if adding {
                                        let a = try await Addon.install(text)
                                        app.prefs.addons.removeAll { $0.id == a.id }
                                        app.prefs.addons.append(a)
                                        Task { await app.refresh() }
                                    } else {
                                        try app.importLink(text.clean)
                                    }
                                    close()
                                } catch { status = error.localizedDescription }
                            }
                        }.disabled(busy || text.clean.isEmpty)
                    }
                }
        }.tint(.white).onAppear { text = initial }.presentationDetents([.medium, .large])
    }
}

#if DEBUG
    struct Discover_Previews: PreviewProvider {
        static var previews: some View { ContentView(selection: .discover).previewDisplayName("Discover") }
    }
    struct DiscoverPaging_Previews: PreviewProvider {
        static var previews: some View {
            let store = Store()
            store.shelves = [
                Shelf(id: "offline", name: "Samples", shows: [.bunny, .tide, .sintel])
            ]
            return NavigationStack {
                Discover().defaultScrollAnchor(.center, for: .initialOffset)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        ValeTabBar(selection: .constant(.discover), compact: false)
                            .padding(.horizontal, 20)
                    }
            }.environmentObject(store).preferredColorScheme(.dark).tint(.white)
                .previewDisplayName("Discover • Middle page")
        }
    }
#endif
