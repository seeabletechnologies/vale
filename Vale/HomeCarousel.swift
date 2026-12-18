import SwiftUI

struct RecommendationLabel: View {
    let feed: HomeFeed
    var body: some View {
        #if os(tvOS)
            HStack(spacing: 24) {
                Text("Recommended for you").font(.system(size: 27, weight: .semibold))
                dots
            }
        #else
            HStack {
                Text("Recommended for you").font(.caption.weight(.semibold))
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(.black.opacity(0.62), in: Capsule())
                Spacer(minLength: 6)
                dots.padding(.horizontal, 10).padding(.vertical, 8)
                    .background(.black.opacity(feed.heroes.count > 1 ? 0.52 : 0), in: Capsule())
            }
        #endif
    }

    @ViewBuilder private var dots: some View {
        if feed.heroes.count > 1 {
            #if os(tvOS)
                let size: CGFloat = 9
            #else
                let size: CGFloat = 5
            #endif
            HStack(spacing: size) {
                ForEach(feed.heroes.indices, id: \.self) { i in
                    Capsule().fill(.white.opacity(feed.index == i ? 1 : 0.48))
                        .frame(width: feed.index == i ? size * 2.8 : size, height: size)
                }
            }.accessibilityHidden(true)
        }
    }
}

struct HomeCarousel: ViewModifier {
    @Binding var feed: HomeFeed
    var active: Bool
    var canRotate: Bool
    let updated: Date?
    let refresh: () async -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var browsing: Bool { active && phase == .active }
    private var slide: String? {
        browsing && canRotate && !reduceMotion && !voiceOver && feed.next != nil ? feed.current?.id : nil
    }

    func body(content: Content) -> some View {
        content
            .task(id: browsing ? updated : nil) {
                guard browsing, let updated else { return }
                let delay = HomeSession.remaining(since: updated)
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                await refresh()
            }
            .task(id: slide) {
                guard slide != nil, let next = feed.next else { return }
                // Warm just one image. A manual skip or leaving Home cancels this work.
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                #if os(tvOS)
                    _ = await TVArt.load(next.backdrop ?? next.poster, width: 2200)
                #else
                    _ = await Art.load(next.backdrop ?? next.poster)
                    if let logo = next.titleLogo, !Task.isCancelled { _ = await Art.load(logo) }
                #endif
            }
            .task(id: slide) {
                guard let slide else { return }
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                guard !Task.isCancelled, slide == feed.current?.id else { return }
                withAnimation(.easeInOut(duration: 0.52)) { feed.move(1) }
            }
    }
}
