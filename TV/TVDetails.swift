import SwiftUI

struct TVDetails: View {
    @EnvironmentObject var app: TVLibrary
    @Environment(\.dismiss) private var dismiss
    @State var show: Show
    @State private var selection: Int?
    @State private var chooseSeason = false
    @State private var related = false
    @FocusState private var focusedTab: Bool?
    @State private var loading = true
    @State private var picks = [Show]()
    var seasons: [Int] {
        Array(Set(show.episodes.map(\.season))).sorted { a, b in (a == 0 ? Int.max : a) < (b == 0 ? Int.max : b) }
    }
    var current: Int { selection ?? app.profile.preferred(show).ep.season }
    var episodes: [Episode] { show.episodes.filter { $0.season == current } }
    var entry: Entry {
        let choice = app.profile.preferred(show)
        guard choice.ep.season != current, let first = episodes.first else { return choice }
        return Entry(show: show, ep: first)
    }
    func name(_ season: Int) -> String { season == 0 ? "Specials" : "Season \(season)" }
    private func tab(_ label: String, more: Bool) -> some View {
        let focused = focusedTab == more
        return Button {
            related = more
        } label: {
            Text(label).font(.system(size: 36, weight: .bold))
                .foregroundStyle(focused ? Color.black : Color.white.opacity(related == more ? 1 : 0.89))
                .padding(.vertical, 13)
                .background {
                    Capsule().fill(focused ? Color.white : Color.black.opacity(0.52)).padding(.horizontal, -20)
                }
                .overlay(alignment: .bottom) {
                    if related == more { Rectangle().fill(Color.vale).frame(height: 4) }
                }
        }
        .buttonStyle(TVUnstyled()).focusEffectDisabled().focused($focusedTab, equals: more)
        .accessibilityAddTraits(related == more ? .isSelected : [])
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(TVPill(round: true)).accessibilityLabel("Back").padding(.leading, 84).padding(.top, 50)
                TVFeature(show: show, details: true, selected: entry).padding(.top, 10)
                HStack(spacing: 48) {
                    if show.series { tab("Episodes", more: false) }
                    tab("More Like This", more: true)
                    if loading { ProgressView() }
                    Spacer()
                    if show.series && !related && !seasons.isEmpty {
                        if seasons.count == 1 {
                            Text(name(current)).font(.system(size: 31, weight: .semibold))
                        } else {
                            Button {
                                chooseSeason = true
                            } label: {
                                HStack(spacing: 14) {
                                    Text(name(current))
                                    Image(systemName: "chevron.down")
                                }
                            }
                            .buttonStyle(TVPill())
                            .fullScreenCover(isPresented: $chooseSeason) {
                                TVChoices(
                                    title: show.name, subtitle: "Choose a season",
                                    values: seasons, current: current, name: name
                                ) { selection = $0 }
                            }
                        }
                    }
                }.frame(height: 76).padding(.horizontal, 84).padding(.top, 44).focusSection()
                Group {
                    if related || !show.series {
                        if picks.isEmpty {
                            Text(loading ? "Finding similar titles…" : "No similar titles in these catalogues.")
                                .padding(.leading, 84)
                        } else {
                            TVShows(heading: "", shows: picks, landscape: true)
                        }
                    } else if episodes.isEmpty {
                        Text(loading ? "Loading episodes…" : "No episodes in this catalogue.").padding(.leading, 84)
                    } else {
                        TVRail(heading: "") {
                            ForEach(episodes) { ep in
                                let item = Entry(show: show, ep: ep)
                                let marker = app.profile.history.first { $0.id == ep.id }
                                TVTile(
                                    art: ep.image.or(show.backdrop ?? show.poster),
                                    title: ep.name == "Episode \(ep.number)" ? ep.name : "\(ep.number). \(ep.name)",
                                    subtitle: ep.available ? "" : "Coming \(ep.release.prefix(10))",
                                    progress: marker?.fraction, width: 568
                                ) { app.play(item) }
                                .disabled(!ep.available).opacity(ep.available ? 1 : 0.6)
                                .contextMenu {
                                    Button("Sources") { app.sourceEntry = item }
                                    if marker != nil {
                                        Button("Start Over") {
                                            app.profile.history.removeAll { $0.id == item.id }
                                            app.play(item)
                                        }
                                    }
                                }
                            }
                        }.id(current)
                    }
                }.padding(.top, 30)
                if !show.summary.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("About \(show.name)").font(.system(size: 38, weight: .bold))
                        Text(show.summary).font(.system(size: 30)).lineSpacing(6).foregroundStyle(
                            .white.opacity(0.82))
                        if !show.credits.isEmpty {
                            Text(show.credits.prefix(6).joined(separator: ", ")).font(.system(size: 27))
                                .foregroundStyle(.white.opacity(0.82))
                        }
                    }.padding(.horizontal, 84).padding(.top, 65).focusable()
                }
            }.padding(.bottom, 90)
        }
        .scrollIndicators(.hidden)
        .background(TVBackdrop(show: show, details: true))
        .ignoresSafeArea()
        .task(id: show.id) {
            if !show.series { related = true }
            guard !app.preview else {
                loading = false
                return
            }
            let full = await API.details(show, app.profile.addons)
            guard !Task.isCancelled else { return }
            show = full
            picks = Discovery.related(to: full, in: app.titles)
            guard !app.kids else {
                loading = false
                return
            }
            let extra = await API.genreMatches(full, addons: app.profile.addons, hidden: app.profile.hidden)
            guard !Task.isCancelled else { return }
            picks = Discovery.related(
                to: full, in: app.titles + extra, seen: Set(app.profile.history.map { $0.entry.show.id }),
                vary: true)
            loading = false
        }
    }
}

struct TVSources: View {
    @EnvironmentObject var app: TVLibrary
    let entry: Entry
    var choose: (Stream) -> Void
    @State private var sources: [Stream] = []
    @State private var loading = true
    var body: some View {
        VStack(alignment: .leading, spacing: 27) {
            Text("Sources").font(.title.bold())
            Text(entry.show.name + (entry.show.series ? "    " + entry.ep.tileLabel : "")).foregroundStyle(
                .white.opacity(0.88))
            if loading {
                ProgressView("Checking enabled add-ons…")
            } else if sources.isEmpty {
                Text(
                    app.kids
                        ? "No streams available for this title."
                        : "No streams available. Install a stream provider under Settings → General → Add-ons.")
            } else {
                List(sources) { source in
                    let blocked = source.torrent && app.profile.route == .off
                    Button {
                        choose(source)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(
                                [
                                    source.provider, source.quality > 0 ? source.label : "",
                                    source.torrent && app.profile.route == .local
                                        ? "Torrent on Apple TV" : source.kind,
                                ].filter {
                                    !$0.isEmpty
                                }.joined(separator: "  •  ")
                            ).bold()
                            Text(blocked ? app.profile.torrentHelp : source.note)
                                .font(.system(size: 26)).lineLimit(2)
                        }
                    }.disabled(blocked)
                }
            }
            Spacer()
        }
        // A sheet shrinks to fit its content, and a list has no height of its own.
        .frame(width: 1300, height: 820, alignment: .topLeading).padding(75)
            .task(id: entry.id) {
                sources = await API.sources(entry, app.profile.addons).sorted {
                    $0.rank(limit: app.profile.quality, prefer: "Automatic")
                        > $1.rank(limit: app.profile.quality, prefer: "Automatic")
                }
                loading = false
            }
    }
}
