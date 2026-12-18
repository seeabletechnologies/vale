import AVKit
import SwiftUI

struct Details: View {
    @EnvironmentObject var app: Store
    @Environment(\.dismiss) var close
    @Environment(\.openURL) var open
    @State var show: Show
    @State var season = 1
    @State var more = false
    @State var sources: Entry?
    @State var loading = true
    @State var downloadOptions = false
    @State var target: Entry?
    @State private var recommendations: [Show]?
    @State private var loadedRelated = false
    var entry: Entry {
        let planned = app.planned(show)
        guard show.series, planned.ep.season != season,
              let ep = episodes.first(where: \.available) ?? episodes.first else { return planned }
        return Entry(show: show, ep: ep)
    }
    var episodes: [Episode] { show.episodes.filter { $0.season == season } }
    var seasons: [Int] {
        let numbers = Set(show.episodes.map(\.season))
        return numbers.filter { $0 > 0 }.sorted() + (numbers.contains(0) ? [0] : [])
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                FeatureArtwork(show: show, details: true) { art, title in
                    art
                        .frame(height: 333)
                        .overlay(
                            LinearGradient(
                                colors: [.black.opacity(0.27), .clear, .clear, .black], startPoint: .top,
                                endPoint: .bottom)
                        )
                        .overlay(alignment: .bottomLeading) { title.padding(.horizontal, 17).padding(.bottom, 5) }
                }
                VStack(alignment: .leading, spacing: 13) {
                    HStack(spacing: 12) {
                        Text(show.year)
                        if show.series {
                            let count = seasons.filter { $0 > 0 }.count
                            if !loading && count > 0 { Text(count == 1 ? "1 Season" : "\(count) Seasons") }
                        } else {
                            Text(show.runtime)
                        }
                        if show.sample {
                            Text("PREVIEW").font(.caption.bold()).padding(3).overlay(
                                RoundedRectangle(cornerRadius: 3).stroke(.gray))
                        }
                        if app.downloaded(entry) != nil { Label("Offline", systemImage: "checkmark.circle.fill") }
                    }.font(.subheadline)
                    if show.series && (loading || show.episodes.isEmpty) {
                        if loading {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text("No episode metadata. Check your catalogue add-ons.").foregroundStyle(.secondary)
                        }
                    } else {
                        Button {
                            app.play(entry)
                        } label: {
                            Action(playTitle, "play.fill")
                        }.disabled(!entry.ep.available)
                        Button {
                            downloadOptions = true
                        } label: {
                            Action(
                                show.series ? "Download Season \(season)" : "Download", "arrow.down.to.line", true)
                        }
                    }
                    Text(show.summary).font(.subheadline).lineSpacing(2)
                    if show.sample {
                        Text("Fictional series • 20-second artwork demo").font(.caption).foregroundStyle(.secondary)
                    }
                    if !show.credits.isEmpty {
                        Text(show.credits.prefix(5).joined(separator: ", ")).font(.caption).foregroundStyle(
                            .secondary)
                    }
                    HStack {
                        Spacer()
                        Save(show: show, small: true)
                        Spacer()
                        Button {
                            sources = entry
                        } label: {
                            Tool(label: "Sources", icon: "square.3.layers.3d")
                        }
                        Spacer()
                        if !show.trailer.isEmpty || show.sample {
                            Button {
                                trailer()
                            } label: {
                                Tool(label: "Trailer", icon: "play.rectangle")
                            }
                            Spacer()
                        } else {
                            Menu {
                                ForEach(1...5, id: \.self) { i in
                                    Button(String(repeating: "★", count: i)) { app.prefs.ratings[show.id] = i }
                                }
                            } label: {
                                Tool(label: app.prefs.ratings[show.id].map { "\($0) / 5" } ?? "Rate", icon: "star")
                            }
                            Spacer()
                        }
                    }.padding(.vertical, 6)
                    HStack(spacing: 23) {
                        if show.series { section("Episodes", false) }
                        section("More Like This", true)
                    }.overlay(alignment: .bottom) { Divider() }
                    if show.series && !more {
                        if !loading && !seasons.isEmpty { seasonMenu }
                        if !loading { ForEach(episodes) { ep in episode(ep) } }
                    } else if let recommendations, !recommendations.isEmpty {
                        GridPosters(shows: recommendations)
                    } else if loadedRelated {
                        Text("No similar titles in your catalogues yet.").foregroundStyle(.secondary)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }.padding(.horizontal, 17)
            }.padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top).toolbar(.hidden, for: .tabBar, .navigationBar)
        .overlay(alignment: .top) {
            HStack {
                Button {
                    close()
                } label: {
                    Image(systemName: "chevron.left").frame(width: 40, height: 40)
                }.glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Back")
                Spacer()
                ShareLink(item: show.id.hasPrefix("tt") ? "https://www.imdb.com/title/" + show.id + "/" : show.name)
                {
                    Image(systemName: "square.and.arrow.up").frame(width: 40, height: 40)
                }.glassEffect(.regular.interactive(), in: .circle)
            }.padding(.horizontal, 18).padding(.top, 5)
        }
        .safeAreaInset(edge: .bottom) { EmptyView() }
        .task(id: show.id) {
            guard loading else { return }
            let full = await API.details(show, app.prefs.addons)
            guard !Task.isCancelled else { return }
            show = full
            let planned = app.planned(full).ep.season
            season = seasons.contains(planned) ? planned : seasons.first ?? 1
            loading = false
        }
        .task(id: !loading && (more || !show.series)) {
            guard !loading, more || !show.series, !loadedRelated else { return }
            let local = app.titles
            recommendations = related(in: local)
            let extra = await API.genreMatches(show, addons: app.prefs.addons, hidden: app.prefs.hidden)
            guard !Task.isCancelled else { return }
            if !extra.isEmpty { recommendations = related(in: extra + local) }
            loadedRelated = true
        }
        .sheet(item: $sources) { e in Sources(entry: e) }
        .confirmationDialog("Download quality", isPresented: $downloadOptions, titleVisibility: .visible) {
            ForEach([0, 2160, 1080, 720], id: \.self) { q in
                Button(q == 0 ? "Best available" : "Up to \(q)p") {
                    app.prefs.offline = q
                    if show.series {
                        for ep in episodes { app.queue(Entry(show: show, ep: ep)) }
                    } else {
                        app.queue(entry)
                    }
                }
            }
            if show.series { Button("Download this episode") { app.queue(entry) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Quality is a preference. Check progress in Downloads.")
        }
    }
    var playTitle: String {
        let e = entry
        if app.watching.contains(where: { $0.id == e.id }) {
            return show.series ? "Resume S\(e.ep.season):E\(e.ep.number)" : "Resume"
        }
        return show.series ? "Play Episode \(e.ep.number)" : "Play"
    }
    var seasonMenu: some View {
        Menu {
            ForEach(seasons, id: \.self) { n in
                Button(n == 0 ? "Specials" : "Season \(n)") { season = n }
            }
        } label: {
            HStack {
                Text(season == 0 ? "Specials" : "Season \(season)").bold()
                Image(systemName: "chevron.down").font(.caption)
            }
        }.accessibilityIdentifier("seasonMenu")
    }
    func related(in titles: [Show]) -> [Show] {
        Discovery.related(to: show, in: titles, ratings: app.prefs.ratings, seen: app.seenTitles, vary: true)
    }
    func trailer() {
        if show.sample {
            app.play(entry)
        } else if let u = show.trailer.web {
            if u.host?.contains("youtube.com") == true {
                open(u)
            } else {
                app.play(entry, Stream(url: show.trailer, provider: "Trailer"))
            }
        }
    }
    func section(_ s: String, _ selected: Bool) -> some View {
        Button {
            more = selected
        } label: {
            Text(s).bold().foregroundStyle(more == selected || !show.series ? .white : .gray).padding(.vertical, 10)
                .overlay(alignment: .bottom) {
                    if more == selected || !show.series { Rectangle().fill(.red).frame(height: 3) }
                }
        }
    }
    func episode(_ ep: Episode) -> some View {
        let e = Entry(show: show, ep: ep)
        return HStack(spacing: 12) {
            Button {
                app.play(e)
            } label: {
                HStack(spacing: 12) {
                    Art(ep.image.or(show.background), ep.name).frame(width: 130, height: 76).clipShape(
                        .rect(cornerRadius: 7)
                    )
                    .overlay(alignment: .bottom) {
                        if let h = app.prefs.history.first(where: { $0.id == ep.id }) {
                            ProgressView(value: h.fraction).tint(.red)
                        }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(ep.number). " + ep.name).font(.subheadline.bold()).multilineTextAlignment(.leading)
                        Text(ep.duration.or(String(ep.release.prefix(10)))).font(.caption).foregroundStyle(
                            .secondary)
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }.disabled(!ep.available).contextMenu { Button("Choose Source") { sources = e } }
            if let d = app.prefs.downloads.first(where: { $0.id == e.id }) {
                NavigationLink {
                    Downloads()
                } label: {
                    Image(systemName: d.ready ? "checkmark.circle" : "arrow.down.circle.dotted").font(.title2)
                }
            } else {
                Button {
                    app.queue(e)
                } label: {
                    Image(systemName: "arrow.down.circle").font(.title2).frame(width: 36, height: 42)
                }.disabled(!ep.available)
            }
        }
    }
}
struct Sources: View {
    @EnvironmentObject var app: Store
    @Environment(\.dismiss) var close
    let entry: Entry
    @State var choices = [Stream]()
    @State var selected: Stream?
    @State var pending = true
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Choose Source").font(.title.bold())
                Spacer()
                Button {
                    close()
                } label: {
                    Image(systemName: "xmark").frame(width: 38, height: 38)
                }.glassEffect(.regular, in: .circle)
            }
            Text(entry.ep.label).bold()
            Button {
                selected = nil
            } label: {
                HStack(spacing: 13) {
                    Image(systemName: "wand.and.stars").font(.title2)
                    VStack(alignment: .leading) {
                        Text("Automatic").bold()
                        Text("Best match for your connection").foregroundStyle(.secondary).font(.subheadline)
                    }
                    Spacer()
                    if selected == nil { Image(systemName: "checkmark").bold().foregroundStyle(.red) }
                }.padding().background(.white.opacity(0.09), in: .rect(cornerRadius: 15))
            }
            Text("AVAILABLE STREAMS").font(.caption.bold()).tracking(1).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack {
                    if pending {
                        ProgressView().padding()
                    } else if choices.isEmpty {
                        Text("No streams found. Install a compatible add-on in Library → Add-ons.").foregroundStyle(
                            .secondary)
                    }
                    ForEach(choices) { s in
                        Button {
                            selected = s
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "film").font(.title2)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(s.label).bold().lineLimit(1)
                                    Text([s.kind, s.provider, s.note].joined(separator: " • ")).font(.caption)
                                        .foregroundStyle(.secondary).lineLimit(selected == s ? 7 : 2)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer()
                                Image(systemName: selected == s ? "checkmark" : "chevron.right").foregroundStyle(
                                    selected == s ? .red : .gray)
                            }.padding(.vertical, 7).contentShape(Rectangle())
                        }
                        Divider()
                    }
                }
            }
            if selected?.torrent == true && !app.prefs.peerAllowed {
                Text("Enable peer-to-peer playback in Library → Playback. Peers can see your IP address.").font(
                    .footnote)
            }
            HStack {
                Button {
                    close()
                    app.play(entry, selected)
                } label: {
                    Action(entry.show.series ? "Play Episode" : "Play", "play.fill")
                }
                Button {
                    close()
                    app.queue(entry, chosen: selected)
                } label: {
                    Image(systemName: "arrow.down.to.line").frame(width: 44, height: 44)
                }.glassEffect()
            }.disabled(choices.isEmpty || selected?.torrent == true && !app.prefs.peerAllowed)
        }.padding(22).padding(.top, 5).tint(.white).presentationDetents([.fraction(0.69), .large])
            .presentationDragIndicator(
                .visible
            )
            .task {
                choices = await API.sources(entry, app.prefs.addons)
                if let d = app.downloaded(entry) {
                    choices.insert(Stream(url: d.file.absoluteString, provider: "Downloads"), at: 0)
                }
                pending = false
            }
    }
}
struct GridPosters: View {
    let shows: [Show]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 7)], spacing: 8) {
            ForEach(shows) { s in
                NavigationLink(value: s) {
                    Art(s.poster.or(s.background), s.name).aspectRatio(0.68, contentMode: .fit).clipShape(
                        .rect(cornerRadius: 8))
                }.accessibilityLabel(s.name)
            }
        }
    }
}

#if DEBUG
    struct Series_Previews: PreviewProvider {
        static var previews: some View {
            NavigationStack { Details(show: .tide) }.environmentObject(Store())
                .preferredColorScheme(.dark).tint(.white).previewDisplayName("Series")
        }
    }
#endif
