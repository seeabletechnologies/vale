import ImageIO
import SwiftUI

extension Color {
    static let vale = Color(red: 1, green: 0.115, blue: 0.16)
}

struct TVArt: View {
    let key: String
    var width = 960
    var alignment: Alignment = .center
    var fallback = ""
    @State private var remote: CGImage?
    @State private var loaded = ""
    static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 84 * 1024 * 1024
        return cache
    }()
    static let artwork: [CGImage] = {
        guard let file = Bundle.main.url(forResource: "Stills", withExtension: "png"),
            let src = CGImageSourceCreateWithURL(file as CFURL, nil),
            let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return [] }
        let side = cg.width / 2
        return (0..<4).compactMap { n in
            cg.cropping(to: CGRect(x: n % 2 * side + 2, y: n / 2 * side + 2, width: side - 4, height: side - 4))
        }
    }()
    static func local(_ key: String) -> CGImage? {
        guard key.hasPrefix("art"), let n = Int(key.dropFirst(3)), artwork.indices.contains(n) else { return nil }
        return artwork[n]
    }
    private var token: String { "\(width):\(key)" }
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(
                    colors: [Color(white: 0.14), Color(white: 0.045)], startPoint: .topLeading,
                    endPoint: .bottomTrailing)
                if let cg = Self.local(key) ?? (loaded == token ? remote : nil)
                    ?? Self.cache.object(forKey: token as NSString)
                {
                    Image(decorative: cg, scale: 1)
                        .resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: alignment)
                        .clipped()
                } else if !fallback.isEmpty {
                    Text(fallback).font(.system(size: 31, weight: .medium)).lineLimit(2).multilineTextAlignment(
                        .center
                    ).padding(26)
                }
            }
        }
        .task(id: token) {
            let id = token
            guard let image = await Self.load(key, width: width), !Task.isCancelled else { return }
            remote = image
            loaded = id
        }
        .accessibilityHidden(true)
    }

    static func load(_ key: String, width: Int) async -> CGImage? {
        let id = "\(width):\(key)"
        if let hit = local(key) ?? cache.object(forKey: id as NSString) { return hit }
        guard let url = key.web else { return nil }
        guard let (data, _) = try? await API.session.data(from: url), data.count <= 16_000_000,
            !Task.isCancelled
        else { return nil }
        let limit = width
        let image = await Task.detached(priority: .utility) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceThumbnailMaxPixelSize: limit,
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                ] as CFDictionary)
        }.value
        guard let image, !Task.isCancelled else { return nil }
        cache.setObject(image, forKey: id as NSString, cost: image.bytesPerRow * image.height)
        return image
    }
}

struct TVBackdrop: View {
    var show: Show
    var details = false
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
            let key = show.sample ? (details ? "art1" : "art0") : show.backdrop ?? show.poster
            TVArt(key: key, width: 2200, alignment: show.sample ? .top : .center)
                .frame(width: show.sample ? (details ? 1220 : 1330) : 1650, height: 870)
                .offset(y: show.sample ? (details ? -100 : -80) : 0)
                .mask(
                    LinearGradient(
                        stops: [.init(color: .clear, location: 0), .init(color: .white, location: 0.31)],
                        startPoint: .leading, endPoint: .trailing))
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.96), location: 0),
                    .init(color: .black.opacity(0.68), location: 0.27), .init(color: .clear, location: 0.66),
                ], startPoint: .leading, endPoint: .trailing)
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.32), location: 0), .init(color: .clear, location: 0.26),
                    .init(color: .black.opacity(0.05), location: 0.46), .init(color: .black, location: 0.82),
                ], startPoint: .top, endPoint: .bottom)
        }
        .clipped().ignoresSafeArea()
    }
}

struct TVPill: ButtonStyle {
    var primary = false
    var round = false
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 31, weight: .semibold)).lineLimit(1)
            .padding(.horizontal, round ? 0 : 39).frame(minWidth: round ? 76 : 178, minHeight: 76)
            .foregroundStyle(primary || focused ? Color.black : .white)
            .background(primary || focused ? Color.white : Color.black.opacity(0.25), in: Capsule())
            .glassEffect(.regular, in: .capsule)
            .overlay(Capsule().strokeBorder(.white.opacity(focused ? 1 : 0.19), lineWidth: focused ? 4 : 1.5))
            .shadow(color: .black.opacity(0.4), radius: focused ? 15 : 4, y: 6)
            .scaleEffect(reduced ? 1 : configuration.isPressed ? 0.96 : focused ? 1.06 : 1)
            .animation(.easeOut(duration: 0.17), value: focused)
    }
}

struct TVTile: View {
    let art: String
    let title: String
    var subtitle = ""
    var progress: Double?
    var width: CGFloat = 420
    var poster = false
    var action: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                TVArt(key: art, alignment: art == "art0" ? .top : .center, fallback: title)
                    .frame(width: width, height: width * (poster ? 1.48 : 0.552))
                    .overlay(alignment: .bottom) {
                        if let progress, progress > 0 {
                            GeometryReader { g in
                                Capsule().fill(.white.opacity(0.3))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(Color.vale).frame(width: g.size.width * min(1, progress))
                                    }
                            }.frame(height: 7).padding(.horizontal, 20).padding(.bottom, 16)
                                .background(
                                    LinearGradient(
                                        colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom
                                    ).padding(.top, -34))
                        }
                    }
                    .clipShape(.rect(cornerRadius: 23))
                    .overlay(
                        RoundedRectangle(cornerRadius: 23).strokeBorder(
                            .white.opacity(focused ? 1 : 0.12), lineWidth: focused ? 5 : 1.5)
                    )
                    .shadow(color: .black.opacity(focused ? 0.6 : 0), radius: 18, y: 10)
                Text(title).font(.system(size: 31, weight: .semibold)).padding(.leading, 6)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 26)).foregroundStyle(.white.opacity(0.76)).padding(
                        .leading, 6)
                }
            }.lineLimit(1).foregroundStyle(.white).frame(width: width, alignment: .leading)
        }
        .buttonStyle(TVUnstyled()).focusEffectDisabled().focused($focused)
        .scaleEffect(!reduceMotion && focused ? 1.042 : 1)
        .animation(.smooth(duration: 0.18), value: focused)
        .accessibilityElement(children: .combine)
    }
}

struct TVRail<Content: View>: View {
    var heading: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 21) {
            if !heading.isEmpty {
                Text(heading).font(.system(size: 37, weight: .bold)).padding(.leading, 84)
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 24) { content() }
                    .padding(.horizontal, 84)
            }.scrollClipDisabled().scrollIndicators(.hidden).focusSection()
        }
    }
}

struct TVShows: View {
    @EnvironmentObject var app: TVLibrary
    let heading: String
    let shows: [Show]
    var landscape = false
    var body: some View {
        if !shows.isEmpty {
            TVRail(heading: heading) {
                ForEach(shows) { item in
                    TVTile(
                        art: landscape ? item.backdrop ?? item.poster : item.poster.or(item.background),
                        title: item.name, width: landscape ? 420 : 272, poster: !landscape
                    ) { app.open(item) }
                }
            }
        }
    }
}

struct TVResume: View {
    @EnvironmentObject var app: TVLibrary
    var body: some View {
        let watching = app.profile.watching
        if !watching.isEmpty {
            TVRail(heading: "Continue Watching") {
                ForEach(watching) { item in
                    let s = item.entry.show
                    TVTile(
                        art: item.entry.ep.image.or(s.backdrop ?? s.poster), title: s.name,
                        subtitle: item.tileDetail, progress: item.fraction
                    ) { app.play(item.entry) }
                    .contextMenu {
                        Button("Details") { app.open(s) }
                        Button("Start Over") {
                            app.profile.history.removeAll { $0.id == item.id }
                            app.play(item.entry)
                        }
                        Button("Remove from Continue Watching", role: .destructive) {
                            app.profile.history.removeAll { $0.entry.show.id == s.id }
                        }
                    }
                }
            }
        }
    }
}

// tvOS applies a glass focus surface to plain buttons, including transparent ones.
// These controls draw their own focus feedback or sit invisibly over the video.
struct TVUnstyled: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
