import SwiftUI

/// Draw in cap-height units so the Home mark and both launch sequences share the exact same silhouette.
enum ValeLogo {
    static let duration = 1.65
    static let ratio: CGFloat = 34 / 24
    static let wordWidth: CGFloat = 4.49

    private static func ease(_ time: Double, _ start: Double, _ end: Double) -> CGFloat {
        let t = min(1, max(0, (time - start) / (end - start)))
        return t * t * (3 - 2 * t)
    }

    private static func path(_ points: [(CGFloat, CGFloat)]) -> CGMutablePath {
        let p = CGMutablePath()
        p.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        p.closeSubpath()
        return p
    }

    private static let space = CGColorSpaceCreateDeviceRGB()
    private static func red(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
        CGColor(red: r, green: g, blue: b, alpha: 1)
    }
    private static let front = [red(1, 0.21, 0.23), red(0.74, 0, 0.07)]
    private static let back = [red(1, 0.09, 0.15), red(0.40, 0, 0.04)]

    private static func paint(_ c: CGContext, _ shape: CGPath, colors: [CGColor], shine: CGFloat? = nil) {
        c.saveGState()
        defer { c.restoreGState() }
        c.addPath(shape)
        c.clip(using: .evenOdd)
        if let fill = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) {
            c.drawLinearGradient(fill, start: .zero, end: CGPoint(x: 0, y: 1), options: [])
        }
        if let x = shine,
            let light = CGGradient(
                colorsSpace: space,
                colors: [
                    CGColor(gray: 1, alpha: 0), CGColor(gray: 1, alpha: 0.25), CGColor(gray: 1, alpha: 0),
                ] as CFArray, locations: nil)
        {
            c.drawLinearGradient(
                light, start: CGPoint(x: x - 0.45, y: 0.7),
                end: CGPoint(x: x + 0.45, y: 0.35), options: [])
        }
    }

    static func mark(
        _ c: CGContext, height: CGFloat, down: CGFloat = 1, up: CGFloat = 1,
        shine: CGFloat? = nil
    ) {
        c.saveGState()
        defer { c.restoreGState() }
        c.scaleBy(x: height, y: height)
        let w = ratio
        func band(_ start: CGFloat, _ colors: [CGColor], _ from: CGFloat, _ to: CGFloat) {
            guard to > from else { return }
            let a = w * (start + (0.32 - start) * from)
            let b = w * (start + (0.32 - start) * to)
            let d = w * 0.36
            paint(c, path([(a, from), (a + d, from), (b + d, to), (b, to)]), colors: colors, shine: shine)
        }
        band(0.64, back, 1 - up, 1)
        band(0, front, 0, down)
    }

    static func opacity(at time: Double) -> Double { 1 - ease(time, 1.35, duration) }

    static func draw(_ c: CGContext, size: CGSize, time: Double) {
        let open = ease(time, 0.46, 1.03)
        let cap = min(size.width * 0.64 / wordWidth, size.height * 0.125)
        let height = cap * (1.52 - 0.52 * open)
        let width = ratio + (wordWidth - ratio) * open
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: (size.width - width * height) / 2, y: (size.height - height) / 2)
        c.scaleBy(x: height, y: height)
        let shine = -1 + 6.5 * ease(time, 0.52, 1.29)
        mark(c, height: 1, down: ease(time, -0.04, 0.24), up: ease(time, 0.17, 0.43), shine: shine)
        guard open > 0 else { return }
        // Reveal the lettering parallel to the V's trailing edge, without stretching the glyphs.
        c.beginPath()
        c.addPath(path([(0, 0), (width + 0.04, 0), (width + 0.04 - 0.45 * (1 - open), 1), (0, 1)]))
        c.clip()
        let a = path([
            (1.09, 1), (1.54, 0), (1.99, 0), (2.44, 1), (2.01, 1), (1.945, 0.83), (1.585, 0.83), (1.52, 1),
        ])
        a.addPath(path([(1.765, 0.29), (1.66, 0.59), (1.87, 0.59)]))
        let l = path([(2.52, 0), (2.92, 0), (2.92, 0.71), (3.42, 0.71), (3.42, 1), (2.52, 1)])
        let e = path([
            (3.52, 0), (4.49, 0), (4.49, 0.26), (3.91, 0.26), (3.91, 0.38), (4.42, 0.38),
            (4.42, 0.62), (3.91, 0.62), (3.91, 0.74), (4.49, 0.74), (4.49, 1), (3.52, 1),
        ])
        for letter in [a, l, e] { paint(c, letter, colors: front, shine: shine) }
    }
}

struct ValeOpening: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @State private var finished = false

    func body(content: Content) -> some View {
        content.overlay {
            if !finished {
                OpeningFrames(reduced: reduced)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                    #if os(iOS)
                        .onTapGesture { finished = true }
                    #else
                        .allowsHitTesting(false)
                    #endif
                    .task {
                        try? await Task.sleep(for: .seconds(reduced ? 0.25 : ValeLogo.duration))
                        finished = true
                    }
            }
        }
        .onOpenURL { _ in finished = true }
        .onChange(of: phase) { if phase == .background { finished = true } }
    }
}

private struct OpeningFrames: View {
    let reduced: Bool
    @State private var start = Date()
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduced)) { timeline in
            let time = reduced ? 1.3 : timeline.date.timeIntervalSince(start)
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                context.withCGContext { ValeLogo.draw($0, size: size, time: time) }
            }.opacity(ValeLogo.opacity(at: time))
        }
    }
}
