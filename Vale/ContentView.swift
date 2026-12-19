import AVKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

struct ContentView: View {
    @StateObject var app = Store()
    @Environment(\.scenePhase) var phase
    @State private var compactTabs = false
    @FocusState private var searchFocused: Bool
    private var editingSearch: Bool { selection == .search && searchFocused }
    @State private var hiddenBarOn: Destination?
    @State private var tabDrop: CGFloat = 0
    @State private var orientation = PlayerOrientation()
    @State var selection: Destination = .home
    var body: some View {
        TabView(selection: $selection) {
            Tab("Home", systemImage: "house.fill", value: .home) { stack(.home) { Home() } }
            Tab("Discover", systemImage: "safari", value: .discover) { stack(.discover) { Discover() } }
            Tab("Search", systemImage: "magnifyingglass", value: .search) { stack(.search) { SearchView(focus: $searchFocused) } }
            Tab("Library", systemImage: "books.vertical", value: .library) { stack(.library) { Library() } }
        }
        // The glass indicator must outlive a tab switch, including the first visit to a tab.
        .overlay(alignment: .bottom) {
            if hiddenBarOn != selection && !editingSearch {
                ValeTabBar(selection: $selection, compact: compactTabs && selection != .discover)
                    .padding(.horizontal, 20).padding(.top, 5).padding(.bottom, 5 - tabDrop)
            }
        }
        .preferredColorScheme(.dark).tint(.white)
        .onGeometryChange(for: CGFloat.self) { geometry in
            min(16, max(0, geometry.safeAreaInsets.bottom - 18))
        } action: {
            tabDrop = $0
        }
        .onChange(of: selection) { compactTabs = false }
        .task { app.begin() }
        .onChange(of: phase) { _, p in
            if p != .active {
                app.flush()
            } else {
                app.sync()
                app.syncWatchlists()
            }
        }
        .onOpenURL { app.handle($0) }
        .fullScreenCover(item: $app.playback, onDismiss: { orientation.restore() }) { play in
            Cinema(play: play).id(play.id).preferredColorScheme(.dark).tint(.white)
                .background(PlayerWindow(orientation: orientation))
        }
        .sheet(isPresented: Binding(get: { app.addURL != nil }, set: { if !$0 { app.addURL = nil } })) {
            LinkForm(initial: app.addURL ?? "").preferredColorScheme(.dark)
        }
        .alert("Vale", isPresented: Binding(get: { app.message != nil }, set: { if !$0 { app.message = nil } })) {
            Button("OK") { app.message = nil }
        } message: {
            Text(app.message ?? "")
        }
        .environmentObject(app)
        .environment(\.colorScheme, .dark)
    }
    func stack<V: View>(_ tab: Destination, @ViewBuilder view: () -> V) -> some View {
        NavigationStack {
            view()
                .onScrollGeometryChange(for: CGFloat.self) { metrics in
                    max(0, metrics.contentOffset.y + metrics.contentInsets.top)
                } action: { previous, offset in
                    guard selection == tab, tab != .discover else { return }
                    if offset < 12 || offset < previous - 2 {
                        compactTabs = false
                    } else if offset > 60 && offset > previous + 2 {
                        compactTabs = true
                    }
                }
                // Each NavigationStack must reserve its own space for the shared overlay.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !(tab == .search && editingSearch) {
                        Color.clear
                            .frame(height: ValeTabBar.height(compact: compactTabs && tab != .discover) + 10 - tabDrop)
                            .allowsHitTesting(false)
                    }
                }
                .onAppear { if hiddenBarOn == tab { hiddenBarOn = nil } }
                .onDisappear { if selection == tab { hiddenBarOn = tab } }
                .navigationDestination(for: Show.self) { s in Details(show: s) }
                .navigationDestination(for: Route.self) { $0.page }
        }
        .toolbar(.hidden, for: .tabBar)
    }
}
/// Pages that hold title links must be pushed by value too. A title link inside a page opened
/// with a view-builder NavigationLink opens the wrong page or lands on another tab.
enum Route: Hashable {
    case myList, downloads, upcoming
    @ViewBuilder var page: some View {
        switch self {
        case .myList: MyList()
        case .downloads: Downloads()
        case .upcoming: Upcoming()
        }
    }
}
struct Mark: View {
    var body: some View {
        Canvas { c, size in
            c.withCGContext { ValeLogo.mark($0, height: size.height) }
        }.frame(width: 34, height: 24).accessibilityLabel("Vale")
    }
}
struct Art: View {
    let key: String
    var title = ""
    var shade: Binding<Color>?
    var onFailure: (() -> Void)?
    var showPlaceholder: Bool
    init(
        _ key: String, _ title: String = "", shade: Binding<Color>? = nil, showPlaceholder: Bool = true,
        onFailure: (() -> Void)? = nil
    ) {
        self.showPlaceholder = showPlaceholder
        self.onFailure = onFailure
        self.key = key
        self.title = title
        self.shade = shade
    }
    @State private var picture: UIImage?
    static let images: NSCache<NSString, UIImage> = NSCache()
    static let stills: [UIImage] = (0...3).compactMap { i in
        guard let cg = UIImage(named: "Stills.png")?.cgImage else { return nil }
        let side = cg.width / 2
        return cg.cropping(to: CGRect(x: i % 2 * side + 2, y: i / 2 * side + 2, width: side - 4, height: side - 4))
            .map { UIImage(cgImage: $0) }
    }
    static func local(_ key: String) -> UIImage? {
        guard key.hasPrefix("art"), let i = Int(key.dropFirst(3)), stills.indices.contains(i) else {
            return images.object(forKey: key as NSString)
        }
        return stills[i]
    }
    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(
                    colors: [Color(white: 0.17), Color(white: 0.065)], startPoint: .topLeading,
                    endPoint: .bottomTrailing)
                if let image = Self.local(key) ?? picture {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if showPlaceholder {
                    Text(title).font(.headline).multilineTextAlignment(.center).padding(8)
                }
            }.frame(width: g.size.width, height: g.size.height).clipped()
        }
        .task(id: key) {
            picture = nil
            let loaded = await Self.load(key)
            guard !Task.isCancelled else { return }
            guard let image = loaded else {
                onFailure?()
                return
            }
            picture = image
            if let shade {
                let value = key.hasPrefix("art") ? Color(red: 0.38, green: 0.15, blue: 0.075) : Self.color(image)
                withAnimation(.easeInOut(duration: 0.55)) { shade.wrappedValue = value }
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel(title)
    }
    static func load(_ key: String) async -> UIImage? {
        if let local = local(key) { return local }
        guard let url = key.web else { return nil }
        let image: UIImage?
        if let saved = UIImage(contentsOfFile: Disk.cover(key).path) {
            image = saved
        } else if let (data, response) = try? await URLSession.shared.data(from: url),
            let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
            data.count < 15_000_000
        {
            image = await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: 1280, height: 1280))
        } else {
            return nil
        }
        guard let image, !Task.isCancelled else { return nil }
        images.countLimit = 80
        images.setObject(image, forKey: key as NSString)
        return image
    }
    static func color(_ image: UIImage) -> Color {
        guard let ci = CIImage(image: image) else { return .black }
        let f = CIFilter.areaAverage()
        f.inputImage = ci
        f.extent = ci.extent
        guard let out = f.outputImage else { return .black }
        var bytes = [UInt8](repeating: 0, count: 4)
        CIContext().render(
            out, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB())
        return Color(red: Double(bytes[0]) / 365, green: Double(bytes[1]) / 365, blue: Double(bytes[2]) / 365)
    }
}
// The image and its title change together, including when a backdrop fails offline.
struct FeatureArtwork<Content: View>: View {
    let show: Show
    var details = false
    var centered = false
    var shade: Binding<Color>?
    @ViewBuilder var layout: (Art, Wordmark?) -> Content
    @State private var failed = Set<String>()

    var body: some View {
        let backdrop = show.sample && !details ? show.poster : show.backdrop
        let clean = backdrop.flatMap { failed.contains($0) ? nil : $0 }
        let poster = show.poster.web == nil || failed.contains(show.poster) ? "" : show.poster
        let key = clean ?? poster
        let hasTitle = clean != nil || key.isEmpty
        let art = Art(key, show.name, shade: shade, showPlaceholder: false) {
            if !key.isEmpty { failed.insert(key) }
        }
        layout(art, hasTitle ? Wordmark(show: show, centered: centered) : nil)
    }
}

struct Wordmark: View {
    let show: Show
    var centered = false
    @State private var logo: UIImage?
    private var alignment: Alignment { centered ? .bottom : .bottomLeading }

    var body: some View {
        Group {
            if show.sample {
                Text("BLACK TIDE").font(.system(size: 41, weight: .black)).fontWidth(.compressed).tracking(3)
                    .lineLimit(1).minimumScaleFactor(0.55)
                    .foregroundStyle(Color(red: 1, green: 0.916, blue: 0.78))
                    .scaleEffect(x: 0.86, y: 1.12, anchor: centered ? .center : .leading)
            } else if let logo {
                Image(uiImage: logo).resizable().scaledToFit()
                    .frame(maxWidth: 254, maxHeight: 80, alignment: alignment)
            } else {
                Text(show.name).font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.55)
                    .multilineTextAlignment(centered ? .center : .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment)
        .shadow(color: .black.opacity(0.8), radius: 5, y: 2)
        .accessibilityHidden(true)
        .task(id: show.titleLogo) {
            logo = nil
            guard let key = show.titleLogo, let image = await Art.load(key), !Task.isCancelled else { return }
            logo = Self.trimmed(image)
        }
    }

    // Measure actual ink in a small alpha mask, then crop the original at full resolution.
    static func trimmed(_ image: UIImage) -> UIImage? {
        guard let source = image.cgImage else { return nil }
        let scale = min(1, 320.0 / Double(max(source.width, source.height)))
        let width = max(1, Int(Double(source.width) * scale))
        let height = max(1, Int(Double(source.height) * scale))
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            let data = context.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        var left = width
        var right = -1
        var top = height
        var bottom = -1
        var count = 0
        for y in 0..<height {
            for x in 0..<width where data[y * context.bytesPerRow + x * 4 + 3] > 24 {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
                count += 1
            }
        }
        // Skip transparent placeholders and opaque thumbnails passed off as logos.
        guard count > 10, count < width * height * 95 / 100 else { return nil }
        let bounds = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
            .insetBy(dx: -1, dy: -1)
            .applying(
                .init(scaleX: CGFloat(source.width) / CGFloat(width), y: CGFloat(source.height) / CGFloat(height))
            )
            .integral.intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard let crop = source.cropping(to: bounds) else { return nil }
        return UIImage(cgImage: crop, scale: image.scale, orientation: image.imageOrientation)
    }
}
struct Action: View {
    let title: String, icon: String
    var secondary = false
    init(_ title: String, _ icon: String, _ secondary: Bool = false) {
        self.title = title
        self.icon = icon
        self.secondary = secondary
    }
    var body: some View {
        Label(title, systemImage: icon).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(
            0.75
        )
        .frame(maxWidth: .infinity).frame(height: 44).foregroundStyle(secondary ? .white : .black)
        .background(secondary ? Color.white.opacity(0.18) : Color.white, in: .rect(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(.white.opacity(0.15), lineWidth: 0.6))
    }
}
struct Save: View {
    @EnvironmentObject var app: Store
    let show: Show
    var small = false
    var body: some View {
        let saved = app.listed(show)
        Button {
            app.saveShow(show)
        } label: {
            if small {
                Tool(label: "My List", icon: saved ? "checkmark" : "plus")
            } else {
                Action("My List", saved ? "checkmark" : "plus", true)
            }
        }.sensoryFeedback(.selection, trigger: saved)
    }
}
struct Tool: View {
    var label: String, icon: String
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title2).frame(height: 27)
            Text(label).font(.caption)
        }
        .frame(minWidth: 65, minHeight: 46).contentShape(Rectangle())
    }
}
struct Rail: View {
    let title: String, items: [Show]
    var ranked = false
    @EnvironmentObject var app: Store
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.title3.bold()).padding(.horizontal, 16)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 7) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, s in
                            NavigationLink(value: s) {
                                HStack(spacing: -12) {
                                    if ranked {
                                        Text("\(i+1)").font(.system(size: 110, weight: .black, design: .rounded))
                                            .foregroundStyle(.gray)
                                    }
                                    Art(s.poster.or(s.background), s.name).frame(width: 120, height: 174).clipShape(
                                        .rect(cornerRadius: 8))
                                }
                            }.contextMenu {
                                Save(show: s)
                                Button("Play", systemImage: "play.fill") {
                                    Task { app.play(app.planned(await API.details(s, app.prefs.addons))) }
                                }
                            }
                        }
                    }.padding(.horizontal, 16)
                }.scrollIndicators(.hidden)
            }
        }
    }
}
struct ResumeRail: View {
    @EnvironmentObject var app: Store
    var body: some View {
        let items = app.watching
        VStack(alignment: .leading, spacing: 8) {
            Text(items.isEmpty ? "Watch Now" : "Continue Watching").font(.title3.bold()).padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                    if items.isEmpty {
                        ForEach(Show.samples.reversed()) { s in thumb(Entry(show: s, ep: s.first)) }
                    } else {
                        ForEach(items) { h in
                            thumb(h.entry, history: h).contextMenu {
                                Button("Restart") {
                                    app.prefs.history.removeAll { $0.id == h.id }
                                    app.play(h.entry)
                                }
                                Button("Remove from history", role: .destructive) {
                                    app.prefs.history.removeAll { $0.id == h.id }
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 16)
            }.scrollIndicators(.hidden)
        }
    }
    func thumb(_ e: Entry, history: History? = nil) -> some View {
        Button { app.play(e) } label: {
            ResumeTile(entry: e, history: history)
        }.buttonStyle(.plain)
    }
}
struct ResumeTile: View {
    let entry: Entry
    let history: History?
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Art(entry.ep.image.or(entry.show.background).or(entry.show.poster))
                .frame(width: 176, height: 99)
                .overlay { Image(systemName: "play.fill").padding(10).glassEffect(.regular, in: .circle) }
                .overlay(alignment: .bottom) {
                    if let history {
                        GeometryReader { bar in
                            ZStack(alignment: .leading) {
                                Color.white.opacity(0.38)
                                Color.red.frame(width: bar.size.width * history.fraction)
                            }
                        }.frame(height: 4)
                    } else {
                        Text(entry.show.name).font(.caption.bold()).shadow(radius: 3).padding(5)
                    }
                }
                .clipShape(.rect(cornerRadius: 8))
                .accessibilityHidden(true)
            if let history {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.show.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.9)
                    Text(history.tileDetail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .frame(width: 176, alignment: .leading).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.show.name)
        .accessibilityValue(history.map { "\($0.tileDetail), \(Int($0.fraction * 100)) percent watched" } ?? "")
    }
}
struct Home: View {
    @EnvironmentObject var app: Store
    @State var filter = ""
    @State var shade = Color(red: 0.33, green: 0.13, blue: 0.055)
    @State var selecting = false
    @State var routing: Show?
    @State var loading = false
    @State private var feed = HomeFeed()
    // Home opens at the top. Some scroll containers only report threshold crossings.
    @State private var visible = true
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func refreshPicks() {
        feed = app.homeSession.snapshot(revision: app.catalogued, filter: filter) { previous in
            var fresh = HomeFeed(shelves: sections, saved: (app.prefs.saved + app.watch.shows).unique(), history: app.prefs.history,
                                 ratings: app.prefs.ratings, previous: previous)
            if filter.isEmpty, let last = app.prefs.history.first?.entry.show {
                let matches = Discovery.related(to: last, in: app.titles, ratings: app.prefs.ratings,
                                                seen: app.seenTitles, vary: true)
                fresh.related = Shelf(id: last.id, name: "Because you watched " + last.name, shows: matches)
            }
            return fresh
        }
    }

    private func move(_ direction: Int) {
        guard !loading else { return }
        withAnimation(reduced ? nil : .easeInOut(duration: 0.34)) { feed.move(direction) }
    }

    var sections: [Shelf] {
        if filter.isEmpty { return app.shelves }
        return app.shelves.compactMap { row in
            let shows = row.shows.filter { s in
                switch filter {
                case "Series": return s.series
                case "Films": return !s.series
                case "New & Hot":
                    return (Int(s.year.prefix(4)) ?? 0) >= Calendar.current.component(.year, from: Date()) - 1
                default: return s.genres.contains(filter)
                }
            }
            return shows.isEmpty ? nil : Shelf(id: row.id, name: row.name, shows: shows)
        }
    }
    var body: some View {
        let rows = feed.rows
        let browsing = !selecting && routing == nil && !loading && app.playback == nil
            && app.addURL == nil && app.message == nil
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 15) {
                header
                if rows.isEmpty && !filter.isEmpty && !app.refreshing {
                    ContentUnavailableView(
                        "No matches", systemImage: "film",
                        description: Text("Try another filter or add a catalogue."))
                } else {
                    if let featured = feed.current {
                        ZStack {
                            hero(featured).id(featured.id).transition(.opacity)
                        }
                        .overlay(alignment: .top) {
                            RecommendationLabel(feed: feed).padding(.horizontal, 27).padding(.top, 13)
                                .allowsHitTesting(false)
                        }
                        .onScrollVisibilityChange(threshold: 0.55) { visible = $0 }
                        .gesture(HomeSwipe(direction: .left) { move(1) })
                        .gesture(HomeSwipe(direction: .right) { move(-1) })
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Recommended for you, \(featured.name)")
                        .accessibilityAdjustableAction { direction in
                            move(direction == .increment ? 1 : -1)
                        }
                    } else if rows.isEmpty && filter.isEmpty && !app.refreshing {
                        hero(.bunny)
                    }
                    if filter.isEmpty {
                        if !app.watching.isEmpty { ResumeRail() }
                        Rail(title: "My List", items: app.prefs.saved)
                        ForEach(app.watch.lists) { Rail(title: $0.service.listName, items: $0.items) }
                        if app.watching.isEmpty && rows.isEmpty { ResumeRail() }
                    }
                    Rail(title: "More for You", items: feed.picks)
                    ForEach(rows) { Rail(title: $0.name, items: $0.shows) }
                    if app.refreshing && rows.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                    if app.offlineNotice {
                        Text("Couldn’t refresh catalogues. Pull down to retry.").font(.footnote).foregroundStyle(
                            .secondary
                        ).padding(.horizontal)
                    }
                    if filter.isEmpty {
                        Rail(title: "Top 10", items: Array(app.shelves.flatMap(\.shows).unique().prefix(10)), ranked: true)
                        if let related = feed.related { Rail(title: related.name, items: related.shows) }
                    }
                }
            }.padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [shade, shade.opacity(0.22), .black, .black], startPoint: .top, endPoint: .bottom
            ).ignoresSafeArea()
        )
        .onAppear { refreshPicks() }
        .onChange(of: filter) { refreshPicks() }
        .onChange(of: feed.index) { app.homeSession.remember(feed, filter: filter) }
        .onChange(of: app.catalogued) { refreshPicks() }
        .modifier(HomeCarousel(feed: $feed, active: browsing && (visible || feed.current == nil),
                               canRotate: visible && !app.refreshing, updated: app.online ? app.catalogued : nil, refresh: app.refresh))
        .refreshable { await app.refresh() }.toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $routing) { Details(show: $0) }
        .sheet(isPresented: $selecting) {
            NavigationStack {
                List(Set(app.titles.flatMap(\.genres)).sorted(), id: \.self) { genre in
                    Button(genre) {
                        filter = genre
                        selecting = false
                    }
                }.navigationTitle("Categories").toolbar {
                    Button("All") {
                        filter = ""
                        selecting = false
                    }
                }
            }.tint(.white).presentationDetents([.medium, .large])
        }
    }
    var header: some View {
        VStack(spacing: 11) {
            HStack(spacing: 19) {
                Button {
                    filter = ""
                } label: {
                    Mark()
                }
                Spacer()
                NavigationLink(value: Route.myList) {
                    HStack(spacing: 6) {
                        Image(systemName: "bookmark")
                        Text("My List")
                    }.font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(Rectangle())
                }
                NavigationLink(value: Route.downloads) {
                    Image(systemName: "arrow.down.to.line").accessibilityLabel("Downloads")
                }
                NavigationLink(value: Route.upcoming) {
                    Image(systemName: "bell").accessibilityLabel("New arrivals")
                }
            }.font(.title2).padding(.horizontal, 23).frame(height: 37)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(["Series", "Films", "New & Hot", "Categories"], id: \.self) { choice in
                        let category = choice == "Categories"
                        let selected =
                            choice == filter
                            || (category && !["", "Series", "Films", "New & Hot"].contains(filter))
                        Button {
                            if category { selecting = true } else { filter = selected ? "" : choice }
                        } label: {
                            HStack(spacing: 4) {
                                Text(selected ? filter : choice)
                                if category { Image(systemName: "chevron.down").font(.caption) }
                            }
                            .font(.system(size: 14, weight: .medium)).padding(.horizontal, 12).frame(height: 31)
                            .glassEffect(
                                .regular.tint(selected ? .white.opacity(0.3) : .clear).interactive(), in: .capsule)
                        }
                    }
                }.padding(.horizontal, 18)
            }.scrollIndicators(.hidden)
        }
    }
    func hero(_ show: Show) -> some View {
        Color.clear.aspectRatio(1, contentMode: .fit).frame(maxWidth: 600).overlay {
            FeatureArtwork(show: show, centered: true, shade: $shade) { art, title in
                art
                    .overlay(
                        LinearGradient(
                            colors: [.clear, .clear, .black.opacity(0.2), .black.opacity(0.94)], startPoint: .top,
                            endPoint: .bottom)
                    )
                    .contentShape(Rectangle()).onTapGesture { routing = show }
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 10) {
                            title.onTapGesture { routing = show }
                            Text(show.genres.prefix(3).joined(separator: " • ").or(show.year)).font(.subheadline)
                                .lineLimit(1)
                            HStack(spacing: 10) {
                                Button {
                                    loading = true
                                    Task {
                                        let full = await API.details(show, app.prefs.addons)
                                        loading = false
                                        if full.series && full.episodes.isEmpty {
                                            routing = full
                                        } else {
                                            app.play(app.planned(full))
                                        }
                                    }
                                } label: {
                                    Action(loading ? "Loading…" : show.sample ? "Preview" : "Play", "play.fill")
                                }.disabled(loading)
                                Save(show: show)
                            }
                        }.padding(16)
                    }
            }
        }.clipShape(.rect(cornerRadius: 17)).overlay(
            RoundedRectangle(cornerRadius: 17).stroke(.white.opacity(0.14), lineWidth: 0.8)
        )
        .frame(maxWidth: .infinity).padding(.horizontal, 14)
    }
}

// UIKit's directional recognizer can fail vertically without taking over the Home scroll view.
private struct HomeSwipe: UIGestureRecognizerRepresentable {
    let direction: UISwipeGestureRecognizer.Direction
    let action: () -> Void
    func makeUIGestureRecognizer(context: Context) -> UISwipeGestureRecognizer {
        let recognizer = UISwipeGestureRecognizer()
        recognizer.direction = direction
        return recognizer
    }
    func handleUIGestureRecognizerAction(_ recognizer: UISwipeGestureRecognizer, context: Context) {
        action()
    }
}

#if DEBUG
    struct ValeHome_Previews: PreviewProvider {
        static var previews: some View { ContentView() }
    }

#endif
