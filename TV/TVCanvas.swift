import SwiftUI

#if DEBUG
    private struct ValeTVCanvas: View {
        let details: Bool
        @StateObject private var library: TVLibrary = {
            let app = TVLibrary(preview: true)
            app.profile.record(Entry(show: .tide, ep: Show.tide.first), at: 9, total: 20)
            for (i, title) in ["The Crossing", "Haven", "Low Water"].enumerated() {
                var movie = Show(id: "preview\(i)", name: title, background: ["art3", "art1", "art0"][i])
                movie.link = Bundle.main.url(forResource: "Preview", withExtension: "mov")?.absoluteString ?? ""
                app.profile.record(Entry(show: movie, ep: movie.first), at: Double(i + 2) * 900, total: 5100)
            }
            app.profile.history.reverse()
            app.shelves = [Shelf(id: "examples", name: "Trending Now", shows: [.tide] + Show.samples)]
            return app
        }()
        var body: some View {
            TVRoot().environmentObject(library).preferredColorScheme(.dark)
                .onAppear { if details && library.path.isEmpty { library.path = [.tide] } }
        }
    }

    #Preview("Vale TV • Home") { ValeTVCanvas(details: false) }
    #Preview("Vale TV • Episodes") { ValeTVCanvas(details: true) }
    #Preview("Vale TV • Profiles") {
        TVWho().environmentObject({
            let app = TVLibrary(preview: true)
            app.previewProfiles()
            return app
        }()).preferredColorScheme(.dark)
    }
    #Preview("Vale TV • Settings") {
        NavigationStack { TVSettings().environmentObject(TVLibrary(preview: true)) }
            .preferredColorScheme(.dark)
    }
    #Preview("Vale TV • Seasons") {
        TVChoices(
            title: "Black Tide", subtitle: "Choose a season", values: Array(1...20),
            current: 15, name: { "Season " + String($0) }
        ) { _ in }
    }
#endif
