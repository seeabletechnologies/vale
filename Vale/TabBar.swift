import SwiftUI

enum Destination: String, CaseIterable, Identifiable {
    case home = "Home"
    case discover = "Discover"
    case search = "Search"
    case library = "Library"
    var id: Self { self }
}

struct ValeTabBar: View {
    static func height(compact: Bool) -> CGFloat { compact ? 44 : 54 }

    @Binding var selection: Destination
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .caption2) private var textSize: CGFloat = 10

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Destination.allCases) { item in
                let selected = selection == item
                Button {
                    selection = item
                } label: {
                    VStack(spacing: 3) {
                        TabGlyph(item: item)
                            .frame(width: 20, height: 20)
                        if !compact {
                            Text(item.rawValue)
                                .font(.system(size: min(textSize, 14), weight: .medium))
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .foregroundStyle(.white)
                    .opacity(selected ? 1 : contrast == .increased ? 0.84 : 0.62)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selected)
                    .frame(maxWidth: .infinity, minHeight: Self.height(compact: compact))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background {
            TabHighlight(selection: selection, compact: compact)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .padding(.horizontal, 3)
        .frame(maxWidth: 460)
        .background {
            if solid {
                Capsule().fill(Color(white: 0.13))
            } else {
                Capsule().fill(.white.opacity(0.045)).glassEffect(.regular.tint(.black.opacity(0.25)), in: .capsule)
            }
        }
        .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: compact)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }
}

// Keep a single glass capsule in the hierarchy. A new tap can redirect the
// spring from its current position without recreating either endpoint.
private struct TabHighlight: View {
    let selection: Destination
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        GeometryReader { proxy in
            let tabs = Destination.allCases
            let slot = proxy.size.width / CGFloat(tabs.count)
            let index = tabs.firstIndex(of: selection) ?? 0
            let column = direction == .rightToLeft ? tabs.count - 1 - index : index
            let centre = (CGFloat(column) + 0.5) * slot
            lens
                .frame(width: max(0, slot - 12), height: max(0, proxy.size.height - (compact ? 10 : 12)))
                .keyframeAnimator(initialValue: CGFloat.zero, trigger: selection) { content, stretch in
                    content.scaleEffect(x: 1 + stretch, y: 1 - stretch * 0.32)
                } keyframes: { _ in
                    CubicKeyframe(reduceMotion ? 0 : 0.115, duration: 0.12)
                    CubicKeyframe(0, duration: 0.28)
                }
                .position(x: centre, y: proxy.size.height / 2)
                .animation(reduceMotion ? nil : .spring(duration: 0.40, bounce: 0.07), value: selection)
                .environment(\.layoutDirection, .leftToRight)
        }
    }

    @ViewBuilder private var lens: some View {
        if solid {
            Capsule().fill(Color(white: 0.30))
        } else {
            Capsule().fill(.white.opacity(0.07))
                .glassEffect(.clear.tint(.white.opacity(0.08)), in: .capsule)
                .overlay {
                    Capsule().strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.21), .clear, .white.opacity(0.09)],
                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.65)
                }
        }
    }
}

// Keep the same stroke width and optical centre for the four line icons.
private struct TabGlyph: View {
    let item: Destination
    private let stroke = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
    var body: some View {
        Canvas { context, size in
            // All four paths use the same 24-point drawing grid.
            let scale = min(size.width, size.height) / 24
            context.scaleBy(x: scale, y: scale)
            switch item {
            case .home:
                var house = Path()
                house.move(to: CGPoint(x: 2, y: 11))
                house.addQuadCurve(to: CGPoint(x: 4, y: 7.5), control: CGPoint(x: 2, y: 9))
                house.addLine(to: CGPoint(x: 9.5, y: 3))
                house.addQuadCurve(to: CGPoint(x: 14.5, y: 3), control: CGPoint(x: 12, y: 1))
                house.addLine(to: CGPoint(x: 20, y: 7.5))
                house.addQuadCurve(to: CGPoint(x: 22, y: 11), control: CGPoint(x: 22, y: 9))
                house.addLine(to: CGPoint(x: 22, y: 18))
                house.addQuadCurve(to: CGPoint(x: 18, y: 22), control: CGPoint(x: 22, y: 22))
                house.addLine(to: CGPoint(x: 6, y: 22))
                house.addQuadCurve(to: CGPoint(x: 2, y: 18), control: CGPoint(x: 2, y: 22))
                house.closeSubpath()
                house.move(to: CGPoint(x: 9, y: 16.5))
                house.addLine(to: CGPoint(x: 15, y: 16.5))
                context.stroke(house, with: .color(.white), style: stroke)
            case .discover:
                var cards = Path(roundedRect: CGRect(x: 4, y: 1.5, width: 12.5, height: 17), cornerRadius: 3)
                cards.move(to: CGPoint(x: 17, y: 5.5))
                cards.addQuadCurve(to: CGPoint(x: 20.5, y: 9), control: CGPoint(x: 20.5, y: 5.5))
                cards.addLine(to: CGPoint(x: 20.5, y: 19))
                cards.addQuadCurve(to: CGPoint(x: 17, y: 22.5), control: CGPoint(x: 20.5, y: 22.5))
                cards.addLine(to: CGPoint(x: 11.5, y: 22.5))
                cards.addQuadCurve(to: CGPoint(x: 8, y: 19), control: CGPoint(x: 8, y: 22.5))
                context.stroke(cards, with: .color(.white), style: stroke)
                var play = Path()
                play.addLines([CGPoint(x: 8.5, y: 7), CGPoint(x: 13.5, y: 10), CGPoint(x: 8.5, y: 13)])
                play.closeSubpath()
                context.fill(play, with: .color(.white))
                context.stroke(play, with: .color(.white), style: .init(lineWidth: 0.8, lineJoin: .round))
            case .search:
                var lens = Path()
                lens.addArc(
                    center: CGPoint(x: 10, y: 11), radius: 7.6, startAngle: .degrees(-6),
                    endAngle: .degrees(272), clockwise: false)
                lens.move(to: CGPoint(x: 15.5, y: 16.5))
                lens.addLine(to: CGPoint(x: 21.5, y: 22.5))
                context.stroke(lens, with: .color(.white), style: stroke)
                var glint = Path()
                glint.move(to: CGPoint(x: 17.5, y: 0.4))
                for point in [
                    CGPoint(x: 22.5, y: 5.4), CGPoint(x: 17.5, y: 10.4), CGPoint(x: 12.5, y: 5.4),
                    CGPoint(x: 17.5, y: 0.4),
                ] {
                    glint.addQuadCurve(to: point, control: CGPoint(x: 17.5, y: 5.4))
                }
                context.fill(glint, with: .color(.white))
            case .library:
                var books = Path()
                books.addRoundedRect(
                    in: CGRect(x: 1.5, y: 4, width: 4.8, height: 17.5),
                    cornerSize: CGSize(width: 1.25, height: 1.25))
                books.addRoundedRect(
                    in: CGRect(x: 6.3, y: 2, width: 5.2, height: 19.5),
                    cornerSize: CGSize(width: 1.25, height: 1.25))
                let leaning = Path(roundedRect: CGRect(x: 0, y: 0, width: 5.1, height: 17.4), cornerRadius: 1.25)
                books.addPath(leaning, transform: CGAffineTransform(translationX: 12.8, y: 5.1).rotated(by: -0.28))
                context.stroke(books, with: .color(.white), style: stroke)
            }
        }.accessibilityHidden(true)
    }
}
