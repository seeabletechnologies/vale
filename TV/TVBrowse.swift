import SwiftUI

enum TVTab: String, CaseIterable {
    case home = "Home"
    case discover = "Discover"
    case search = "Search"
    case library = "Library"
}

enum TVHeaderSpot: Hashable {
    case profile, settings
    case tab(TVTab)
}

struct TVHeader: View {
    @EnvironmentObject var app: TVLibrary
    let spot: FocusState<TVHeaderSpot?>.Binding
    private var tab: TVTab { app.tab }
    private var focus: TVTab? {
        if case .tab(let page) = spot.wrappedValue { return page }
        return nil
    }
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        ZStack {
            HStack(spacing: 34) {
                Button {
                    app.chooseProfile()
                } label: {
                    TVAvatarArt(icon: app.member.avatar).frame(width: 70, height: 70)
                        .clipShape(.rect(cornerRadius: 14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 19).strokeBorder(.white, lineWidth: 4).padding(-7)
                                .opacity(spot.wrappedValue == .profile ? 1 : 0)
                        }
                        .scaleEffect(!reduced && spot.wrappedValue == .profile ? 1.06 : 1)
                        .animation(.easeOut(duration: 0.17), value: spot.wrappedValue)
                }
                .buttonStyle(TVUnstyled()).focusEffectDisabled().focused(spot, equals: .profile)
                .accessibilityLabel("Switch profiles, \(app.member.name)")
                Text("VALE").font(.system(size: 65, weight: .black, design: .default).width(.expanded))
                    .tracking(-4).foregroundStyle(Color.vale)
                Spacer()
                if !app.kids {
                    Button {
                        app.settings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .buttonStyle(TVPill(round: true)).focused(spot, equals: .settings)
                    .accessibilityLabel("Settings")
                }
            }
            HStack(spacing: 3) {
                ForEach(TVTab.allCases, id: \.self) { page in
                    let active = (focus ?? tab) == page
                    Button {
                        app.tab = page
                    } label: {
                        Text(page.rawValue)
                            .font(.system(size: 30, weight: active ? .bold : .medium))
                            .frame(width: page == .discover ? 204 : 170, height: 61)
                            .foregroundStyle(active ? Color.black : Color.white)
                            .background {
                                if active { Capsule().fill(.white).matchedGeometryEffect(id: "tab", in: selection) }
                            }
                            .overlay(alignment: .bottom) {
                                if tab == page && !active { Capsule().fill(Color.vale).frame(width: 25, height: 4) }
                            }
                    }
                    .buttonStyle(TVUnstyled()).focusEffectDisabled().focused(spot, equals: .tab(page))
                    .accessibilityAddTraits(tab == page ? .isSelected : [])
                }
            }.padding(9).background(.black.opacity(0.28), in: Capsule()).glassEffect(.regular, in: .capsule)
                .overlay(
                    Capsule().strokeBorder(
                        .white.opacity(focus == nil ? 0.13 : 0.8), lineWidth: focus == nil ? 1 : 3)
                )
                .animation(reduced ? nil : .smooth(duration: 0.25), value: focus ?? tab)
        }.padding(.horizontal, 84).frame(height: 80).padding(.top, 54).padding(.bottom, 17).focusSection()
    }
}

struct TVFeature: View {
    @EnvironmentObject var app: TVLibrary
    var show: Show
    var details = false
    var selected: Entry?
    var spotlight = false
    var recommendations: HomeFeed?
    var advance: (() -> Void)?
    @Namespace private var actions
    var body: some View {
        let entry = selected ?? app.profile.preferred(show)
        let resume = app.profile.position(entry.id) > 0
        let attrs = [
            show.year, show.genres.first ?? "",
            show.sample ? "Limited Series" : show.series ? "Series" : show.runtime.or("Film"),
        ]
        let saved = app.listed(show)
        VStack(alignment: .leading, spacing: 0) {
            if let feed = recommendations {
                RecommendationLabel(feed: feed)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(show.sample ? "BLACK TIDE" : show.name)
                    .font(
                        .system(
                            size: show.sample ? 88 : 82, weight: show.sample ? .medium : .bold,
                            design: show.sample ? .serif : .default)
                    )
                    .tracking(show.sample ? 13 : -1.6).lineLimit(1).minimumScaleFactor(0.48)
                    .frame(width: 900, height: 109, alignment: .leading)
                Text(attrs.filter { !$0.isEmpty }.joined(separator: "   •   "))
                    .font(.system(size: 31, weight: .semibold)).lineLimit(1).frame(width: 850, alignment: .leading)
                    .padding(.top, 6)
                Text(
                    show.sample
                        ? "A detective returns home when a fishing boat washes ashore without its crew." : show.summary
                )
                .font(.system(size: 31)).lineSpacing(4).lineLimit(2)
                .frame(width: 690, height: 87, alignment: .topLeading).padding(.top, 16)
            }
            .id(show.id).transition(.opacity)
            HStack(spacing: 24) {
                Button {
                    if spotlight {
                        app.open(show)
                    } else if let selected {
                        app.play(selected)
                    } else {
                        app.play(show)
                    }
                } label: {
                    Label(
                        spotlight ? "Details" : resume ? "Resume" : "Play",
                        systemImage: spotlight ? "info.circle" : "play.fill"
                    )
                    .frame(minWidth: 151)
                }
                .buttonStyle(TVPill(primary: true)).prefersDefaultFocus(true, in: actions)
                Button {
                    app.toggle(show)
                } label: {
                    Label("My List", systemImage: saved ? "checkmark" : "plus")
                }.buttonStyle(TVPill()).accessibilityValue(saved ? "Saved" : "Not saved")
                if details {
                    Button("Sources") { app.sourceEntry = entry }.buttonStyle(TVPill())
                } else if !spotlight {
                    Button {
                        app.open(show)
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(TVPill(round: true)).accessibilityLabel("Details")
                }
                if let advance, recommendations?.next != nil {
                    Button(action: advance) { Image(systemName: "chevron.right") }
                        .buttonStyle(TVPill(round: true)).accessibilityLabel("Next recommendation")
                }
                if show.trailer.web != nil && !show.trailer.contains("youtube.com") {
                    Button("Trailer") {
                        app.playback = TVRequest(
                            entry: entry, source: Stream(url: show.trailer, provider: "Trailer"), trailer: true)
                    }.buttonStyle(TVPill())
                }
            }.padding(.top, 35).focusSection().focusScope(actions)
        }
        .shadow(color: .black.opacity(0.52), radius: 5, y: 2)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 84)
    }
}

struct TVHome: View {
    @EnvironmentObject var app: TVLibrary
    @Binding var feed: HomeFeed
    var rotating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func refreshPicks() {
        feed = app.homeSession.snapshot(revision: app.catalogued) { previous in
            HomeFeed(
                shelves: app.shelves, saved: (app.profile.saved + app.watch.shows).unique(),
                history: app.profile.history, previous: previous)
        }
    }
    var body: some View {
        let browsing = !app.choosing && app.path.isEmpty && !app.settings && app.playback == nil
            && app.sourceEntry == nil && app.notice == nil
        ScrollView {
            VStack(alignment: .leading, spacing: 45) {
                TVFeature(show: feed.current ?? app.feature, recommendations: feed.current == nil ? nil : feed,
                          advance: {
                              withAnimation(reduced ? nil : .easeInOut(duration: 0.35)) { feed.move(1) }
                          })
                    .frame(height: 430)
                if !app.profile.watching.isEmpty {
                    TVResume().padding(.bottom, 35)
                } else if feed.rows.isEmpty && !app.loading {
                    TVShows(heading: "Watch Now", shows: app.samples, landscape: true)
                }
                TVShows(heading: "My List", shows: app.profile.saved, landscape: true)
                ForEach(app.watch.lists) { list in
                    TVShows(heading: list.service.listName, shows: list.items, landscape: true)
                }
                TVShows(heading: "More for You", shows: feed.picks, landscape: true)
                ForEach(feed.rows) { shelf in
                    TVShows(heading: shelf.name, shows: shelf.shows)
                }
                if app.loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if app.shelves.isEmpty {
                    HStack(spacing: 32) {
                        Text("No catalogues loaded").foregroundStyle(.white.opacity(0.83))
                        Button("Retry") { Task { await app.update() } }.buttonStyle(TVPill())
                        if !app.kids { Button("Add-ons") { app.settings = true }.buttonStyle(TVPill()) }
                    }.padding(.horizontal, 84)
                }
            }
            .padding(.bottom, 90)
        }.modifier(TVRewind())
        .onAppear { refreshPicks() }
        .onChange(of: app.catalogued) { refreshPicks() }
        .onChange(of: feed.index) { app.homeSession.remember(feed) }
        // Keep the remote's target stable while the user explores an action or a shelf.
        .modifier(HomeCarousel(feed: $feed, active: browsing && rotating, canRotate: !app.loading,
                               updated: app.catalogued, refresh: app.update))
    }
}

struct TVDiscover: View {
    @EnvironmentObject var app: TVLibrary
    @Binding var feature: Show?
    @State private var genre = "All"
    @State private var category = "All"
    @State private var chooseGenre = false
    @FocusState private var selected: String?
    var body: some View {
        let items = app.titles
        let genres = Array(Set(items.flatMap(\.genres))).sorted()
        let matches = items.filter {
            (category == "All" || ($0.series ? "Series" : "Films") == category)
                && (genre == "All" || $0.genres.contains(genre))
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                TVFeature(show: feature ?? matches.first ?? app.feature, spotlight: true).frame(height: 398)
                HStack(spacing: 25) {
                    ForEach(["All", "Series", "Films"], id: \.self) { name in
                        Button(name) { category = name }.buttonStyle(TVPill(primary: category == name))
                    }
                    Button {
                        chooseGenre = true
                    } label: {
                        HStack(spacing: 14) {
                            Text(genre == "All" ? "Genres" : genre)
                            Image(systemName: "chevron.down")
                        }
                    }.buttonStyle(TVPill())
                        .fullScreenCover(isPresented: $chooseGenre) {
                            TVChoices(
                                title: "Discover", subtitle: "Choose a genre",
                                values: ["All"] + genres.filter { $0 != "All" }, current: genre,
                                name: { $0 == "All" ? "All genres" : $0 }
                            ) { genre = $0 }
                        }
                }.padding(.horizontal, 84).focusSection()
                if matches.isEmpty {
                    Text("No titles match these filters.").padding(.leading, 84)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(272), spacing: 24), count: 6), spacing: 36)
                    {
                        ForEach(matches) { show in
                            TVTile(art: show.poster.or(show.background), title: show.name, width: 272, poster: true)
                            { app.open(show) }
                            .focused($selected, equals: show.id)
                        }
                    }.padding(.horizontal, 84).padding(.top, 10)
                }
            }.padding(.bottom, 90)
        }
        .onChange(of: matches.first?.id, initial: true) { feature = matches.first }
        .onChange(of: selected) {
            if let match = matches.first(where: { $0.id == selected }) { feature = match }
        }
        .modifier(TVRewind())
    }
}

struct TVSearch: View {
    @EnvironmentObject var app: TVLibrary
    @State private var query = ""
    @State private var results = [Show]()
    @State private var busy = false
    @State private var category = "All"
    var body: some View {
        let items = query.clean.isEmpty ? Array(Discovery.popular(app.titles).prefix(24)) : results
        let filtered = items.filter { category == "All" || ($0.series ? "Series" : "Films") == category }
        VStack(alignment: .leading, spacing: 30) {
            HStack(spacing: 24) {
                TextField("Search films and series", text: $query).onSubmit { app.remember(query) }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark")
                    }.buttonStyle(TVPill(round: true)).accessibilityLabel("Clear search")
                }
                ForEach(["All", "Series", "Films"], id: \.self) { name in
                    Button(name) { category = name }.buttonStyle(TVPill(primary: category == name))
                }
            }.padding(.horizontal, 84).padding(.top, 30).focusSection()
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if query.clean.isEmpty && !app.profile.recent.isEmpty {
                        TVRail(heading: "Recent") {
                            ForEach(app.profile.recent, id: \.self) { term in
                                Button(term) { query = term }.buttonStyle(TVPill())
                            }
                            Button("Clear") { app.profile.recent = [] }.buttonStyle(TVPill())
                        }
                    }
                    HStack {
                        Text(
                            query.clean.isEmpty
                                ? "Popular Now"
                                : filtered.isEmpty && !busy ? "No results for “\(query.clean)”" : "Results"
                        )
                        .font(.system(size: 38, weight: .bold))
                        if busy { ProgressView() }
                    }.padding(.horizontal, 84)
                    if app.kids && !query.clean.isEmpty && filtered.isEmpty && !busy {
                        Text("Kids profiles only show titles tagged as family viewing.")
                            .font(.system(size: 29)).foregroundStyle(.white.opacity(0.76)).padding(.horizontal, 84)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(272), spacing: 24), count: 6), spacing: 36)
                    {
                        ForEach(filtered) { show in
                            TVTile(art: show.poster.or(show.background), title: show.name, width: 272, poster: true)
                            {
                                app.remember(query)
                                app.open(show)
                            }
                        }
                    }.padding(.horizontal, 84)
                }.padding(.vertical, 30)
            }.modifier(TVRewind())
        }
        .task(id: query.clean) {
            let term = query.clean
            busy = !term.isEmpty
            guard !term.isEmpty else {
                results = []
                return
            }
            let local = app.titles
            results = Discovery.search(term, local: local, shelves: [])
            let kids = app.kids
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            if kids {
                let safe = await TVKids.search(term, local: local, addons: app.profile.addons)
                guard !Task.isCancelled else { return }
                results = safe
                busy = false
                return
            }
            let lists = await API.shelves(app.profile.addons, query: term, hidden: app.profile.hidden)
            guard !Task.isCancelled else { return }
            let hits = Discovery.search(term, local: local, shelves: lists)
            results = hits
            let refined = await API.searchDetails(hits, shelves: lists, addons: app.profile.addons)
            guard !Task.isCancelled else { return }
            results = Discovery.search(term, local: local, shelves: lists, enriched: refined)
            busy = false
        }
    }
}

struct TVCollection: View {
    @EnvironmentObject var app: TVLibrary
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                HStack(spacing: 24) {
                    Text("Library").font(.system(size: 58, weight: .bold))
                    Spacer()
                    if !app.kids {
                        NavigationLink {
                            TVOpenMagnet().environmentObject(app)
                        } label: {
                            Label("Open Magnet", systemImage: "link")
                        }.buttonStyle(TVPill())
                        Button("Settings & Add-ons") { app.settings = true }.buttonStyle(TVPill())
                    }
                    Button("Refresh") { Task { await app.update() } }.buttonStyle(TVPill())
                }.padding(.horizontal, 84).focusSection()
                TVResume().padding(.bottom, 29)
                if app.profile.saved.isEmpty && app.watch.shows.isEmpty {
                    Text("Choose + My List on a title to save it here.").foregroundStyle(.white.opacity(0.83))
                        .padding(
                            .leading, 84)
                } else {
                    TVShows(heading: "My List", shows: app.profile.saved)
                }
                ForEach(app.watch.lists) { list in
                    TVShows(heading: list.service.listName, shows: list.items)
                }
                TVShows(
                    heading: "Recently Watched", shows: app.profile.history.map(\.entry.show).unique(),
                    landscape: true)
                TVShows(heading: "Try Vale", shows: app.samples, landscape: true)
            }.padding(.top, 42).padding(.bottom, 90)
        }.modifier(TVRewind())
            .onAppear { app.syncWatchlists() }
    }
}

struct TVMain: View {
    @EnvironmentObject var app: TVLibrary
    @State private var discover: Show?
    @State private var home = HomeFeed()
    @FocusState private var header: TVHeaderSpot?
    @State private var rewind = 0
    private var tab: TVTab { app.tab }
    var body: some View {
        VStack(spacing: 0) {
            TVHeader(spot: $header)
            switch tab {
            case .home: TVHome(feed: $home, rotating: header == .tab(.home))
            case .discover: TVDiscover(feature: $discover)
            case .search: TVSearch()
            case .library: TVCollection()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background {
                if tab == .home || tab == .discover {
                    let show = tab == .home ? (home.current ?? app.feature) : discover ?? app.feature
                    TVBackdrop(show: show).id(show.id).transition(.opacity)
                } else {
                    Color.black
                }
            }
            .ignoresSafeArea()
            .defaultFocus($header, .tab(tab))
            .environment(\.rewind, rewind)
            // Back goes to the menu first, where the profile icon is. From the menu it leaves the app.
            .onExitCommand(perform: header == nil ? { toMenu() } : nil)
    }
    private func toMenu() {
        header = .tab(tab)
        rewind += 1
    }
}

private struct TVRewindKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var rewind: Int {
        get { self[TVRewindKey.self] }
        set { self[TVRewindKey.self] = newValue }
    }
}

// Back also returns a page to its top. Rows that stay scrolled up behind the menu would trap the remote there.
private struct TVRewind: ViewModifier {
    @Environment(\.rewind) private var rewind
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var position = ScrollPosition(edge: .top)
    func body(content: Content) -> some View {
        content.scrollIndicators(.hidden).scrollPosition($position)
            .onChange(of: rewind) {
                withAnimation(reduced ? nil : .smooth(duration: 0.35)) { position.scrollTo(edge: .top) }
            }
    }
}

struct TVOpenMagnet: View {
    @EnvironmentObject var app: TVLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var error = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            Text("Open Magnet").font(.system(size: 70, weight: .bold))
            Text(
                "Paste a magnet link using the Apple TV keyboard on your iPhone. Vale plays the largest video in the torrent. Pasted links stay out of your history."
            )
            .font(.system(size: 32)).foregroundStyle(Color(white: 0.87)).lineSpacing(6)
            TextField("magnet:?xt=urn:btih:…", text: $input)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !error.isEmpty { Text(error) }
            HStack(spacing: 28) {
                Button("Play") {
                    do {
                        let entry = try TVServer.magnetEntry(input)
                        guard app.profile.route != .off else {
                            throw Problem("Enable torrent playback in Settings → Torrents.")
                        }
                        input = ""
                        error = ""
                        app.play(entry, Stream(url: entry.show.link, provider: "Magnet"))
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(TVPill(primary: true))
                Button("Back") { dismiss() }.buttonStyle(TVPill())
            }
        }.frame(width: 1180)
    }
}
