import SwiftUI

// Original characters drawn in code on a 100-point square, so they stay sharp at any size.
struct TVAvatarArt: View {
    let icon: TVAvatar
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.width / 100)
            TVPen(context: context).draw(icon)
        }
        .aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

private struct TVPen {
    let context: GraphicsContext
    private let ink = Color(red: 0.09, green: 0.08, blue: 0.13)

    private func color(_ hex: UInt32) -> Color {
        Color(
            red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    private func background(_ top: UInt32, _ bottom: UInt32) {
        context.fill(
            Path(CGRect(x: 0, y: 0, width: 100, height: 100)),
            with: .linearGradient(
                Gradient(colors: [color(top), color(bottom)]), startPoint: CGPoint(x: 20, y: 0),
                endPoint: CGPoint(x: 80, y: 100)))
    }
    private func ellipse(_ x: Double, _ y: Double, _ w: Double, _ h: Double, turn: Double = 0) -> Path {
        Path(ellipseIn: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
            .applying(CGAffineTransform(translationX: x, y: y).rotated(by: turn * .pi / 180))
    }
    private func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ fill: Color, turn: Double = 0) {
        context.fill(ellipse(x, y, w, h, turn: turn), with: .color(fill))
    }
    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ fill: Color) {
        context.fill(
            Path(roundedRect: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), cornerRadius: r),
            with: .color(fill))
    }
    // A filled shape with softened corners.
    private func shape(_ points: [(Double, Double)], _ fill: Color, soft: Double = 4) {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        context.fill(path, with: .color(fill))
        context.stroke(path, with: .color(fill), style: StrokeStyle(lineWidth: soft, lineCap: .round, lineJoin: .round))
    }
    private func line(_ points: [(Double, Double)], _ stroke: Color, _ width: Double) {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        context.stroke(
            path, with: .color(stroke), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
    private func curve(
        _ from: (Double, Double), _ bend: (Double, Double), _ to: (Double, Double), _ stroke: Color, _ width: Double
    ) {
        var path = Path()
        path.move(to: CGPoint(x: from.0, y: from.1))
        path.addQuadCurve(to: CGPoint(x: to.0, y: to.1), control: CGPoint(x: bend.0, y: bend.1))
        context.stroke(path, with: .color(stroke), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }
    private func inside(_ path: Path, _ draw: (TVPen) -> Void) {
        var copy = context
        copy.clip(to: path)
        draw(TVPen(context: copy))
    }
    private func eyes(_ spread: Double, _ y: Double, _ w: Double, _ h: Double, _ fill: Color? = nil) {
        for x in [50 - spread, 50 + spread] {
            oval(x, y, w, h, fill ?? ink)
            oval(x + w * 0.16, y - h * 0.2, w * 0.32, w * 0.32, .white)
        }
    }
    private func smile(_ y: Double, _ w: Double, _ drop: Double, _ stroke: Color? = nil) {
        curve((50 - w / 2, y), (50, y + drop * 2), (50 + w / 2, y), stroke ?? ink, 2.4)
    }
    private func muzzle(_ y: Double) {
        line([(50, y), (50, y + 4)], ink, 2.2)
        curve((50, y + 4), (46, y + 9), (41, y + 5), ink, 2.2)
        curve((50, y + 4), (54, y + 9), (59, y + 5), ink, 2.2)
    }

    func draw(_ icon: TVAvatar) {
        switch icon {
        case .fox:
            background(0x1FB5A8, 0x0B5F73)
            let fur = color(0xF47B2A)
            for side in [1.0, -1.0] {
                func x(_ v: Double) -> Double { 50 + side * v }
                shape([(x(33), 14), (x(8), 33), (x(34), 47)], fur, soft: 5)
                shape([(x(28), 22), (x(16), 33), (x(29), 40)], color(0x5B2A1E), soft: 3)
            }
            box(50, 98, 46, 34, 17, fur)
            var face = Path()
            face.move(to: CGPoint(x: 13, y: 46))
            face.addQuadCurve(to: CGPoint(x: 87, y: 46), control: CGPoint(x: 50, y: 18))
            face.addQuadCurve(to: CGPoint(x: 50, y: 86), control: CGPoint(x: 82, y: 74))
            face.addQuadCurve(to: CGPoint(x: 13, y: 46), control: CGPoint(x: 18, y: 74))
            context.fill(face, with: .color(fur))
            inside(face) { pen in
                pen.oval(22, 72, 44, 38, color(0xFFF3E4), turn: 24)
                pen.oval(78, 72, 44, 38, color(0xFFF3E4), turn: -24)
            }
            eyes(16, 53, 8, 10)
            oval(50, 79, 13, 9, ink)
        case .owl:
            background(0x7B5CE0, 0x3B2A8C)
            let coat = color(0x8A5A3B)
            shape([(22, 18), (44, 34), (24, 46)], coat, soft: 6)
            shape([(78, 18), (56, 34), (76, 46)], coat, soft: 6)
            box(50, 70, 66, 84, 33, coat)
            oval(50, 92, 42, 44, color(0xE7BE8C))
            for (x, y) in [(41.0, 82.0), (50, 82), (59, 82), (45.5, 90), (54.5, 90)] {
                curve((x - 4, y), (x, y + 6), (x + 4, y), color(0xB98355), 2)
            }
            for x in [35.0, 65.0] {
                oval(x, 50, 33, 33, color(0xF9E2B8))
                oval(x, 50, 24, 24, .white)
                oval(x + (x < 50 ? 2 : -2), 50, 14, 15, ink)
                oval(x + (x < 50 ? 5 : 1), 46.5, 4.6, 4.6, .white)
            }
            shape([(45, 60), (55, 60), (50, 69)], color(0xFFB02E), soft: 3)
        case .panda:
            background(0xFF8FA6, 0xE0486E)
            oval(24, 28, 26, 26, ink)
            oval(76, 28, 26, 26, ink)
            box(50, 100, 60, 34, 17, ink)
            oval(50, 55, 76, 66, .white)
            oval(33, 53, 19, 25, ink, turn: 28)
            oval(67, 53, 19, 25, ink, turn: -28)
            oval(35, 51, 7, 8, .white)
            oval(65, 51, 7, 8, .white)
            oval(50, 66, 11, 7.5, ink)
            muzzle(69)
        case .frog:
            background(0xFFD84A, 0xF59E1C)
            let skin = color(0x4DB648)
            box(50, 100, 58, 34, 17, color(0x3C9A3A))
            oval(29, 33, 32, 32, skin)
            oval(71, 33, 32, 32, skin)
            oval(50, 60, 82, 58, skin)
            for x in [29.0, 71.0] {
                oval(x, 32, 21, 21, .white)
                oval(x, 33, 12, 13, ink)
                oval(x + 2.5, 29.5, 4, 4, .white)
            }
            oval(22, 64, 11, 7, color(0xFF9AA2))
            oval(78, 64, 11, 7, color(0xFF9AA2))
            curve((29, 63), (50, 86), (71, 63), ink, 2.8)
            oval(45.5, 54, 2.6, 2.6, color(0x2E7D32))
            oval(54.5, 54, 2.6, 2.6, color(0x2E7D32))
        case .cat:
            background(0xF9C6D8, 0xC86FB0)
            let fur = color(0x454A63)
            for side in [1.0, -1.0] {
                func x(_ v: Double) -> Double { 50 + side * v }
                shape([(x(31), 14), (x(9), 34), (x(34), 46)], fur, soft: 6)
                shape([(x(27), 22), (x(17), 32), (x(29), 38)], color(0xF48FB1), soft: 3)
            }
            box(50, 99, 48, 34, 17, fur)
            oval(50, 56, 74, 60, fur)
            for x in [33.0, 67.0] {
                oval(x, 53, 17, 18, color(0xC9E265))
                oval(x, 53, 6, 15, ink)
                oval(x + 2.5, 48.5, 4, 4, .white)
            }
            shape([(47, 64), (53, 64), (50, 67.5)], color(0xF48FB1), soft: 3)
            curve((50, 69), (46, 75), (41, 71), .white, 2)
            curve((50, 69), (54, 75), (59, 71), .white, 2)
            for side in [1.0, -1.0] {
                line([(50 + side * 22, 66), (50 + side * 40, 62)], .white.opacity(0.8), 1.6)
                line([(50 + side * 22, 70), (50 + side * 40, 71)], .white.opacity(0.8), 1.6)
            }
        case .bear:
            background(0x74C7F5, 0x2E7BD6)
            let fur = color(0x9A6238)
            for x in [25.0, 75.0] {
                oval(x, 30, 25, 25, fur)
                oval(x, 31, 13, 13, color(0xE3AE7C))
            }
            box(50, 100, 60, 36, 18, color(0xE5484D))
            oval(50, 55, 74, 66, fur)
            oval(50, 68, 38, 29, color(0xF0CFA4))
            eyes(17, 49, 8, 9)
            oval(50, 61, 13, 9, ink)
            muzzle(65)
        case .robot:
            background(0xFF9E5E, 0xE6503A)
            line([(50, 12), (50, 26)], color(0x5A6B86), 4)
            oval(50, 12, 11, 11, color(0xFFE15A))
            box(12, 53, 12, 22, 5, color(0x5A6B86))
            box(88, 53, 12, 22, 5, color(0x5A6B86))
            box(50, 99, 46, 30, 8, color(0xA9BBD3))
            box(50, 52, 72, 54, 17, color(0xDCE7F5))
            box(50, 52, 57, 37, 12, color(0x17233F))
            for x in [37.0, 63.0] {
                oval(x, 48, 12, 14, color(0x58F0E0))
                oval(x + 2, 44.5, 4, 4, .white)
            }
            curve((41, 60), (50, 68), (59, 60), color(0x58F0E0), 2.8)
        case .astronaut:
            background(0x2B3A8F, 0x0D1238)
            for (x, y, d) in [(12.0, 18.0, 2.6), (88, 14, 3.2), (80, 34, 1.8), (10, 52, 2), (91, 62, 2.4), (30, 8, 1.8)] {
                oval(x, y, d, d, .white.opacity(0.9))
            }
            box(50, 100, 76, 38, 19, color(0xE8EDF6))
            box(50, 96, 20, 12, 3, color(0xE5484D))
            box(16, 49, 10, 24, 5, color(0xB7C3D8))
            box(84, 49, 10, 24, 5, color(0xB7C3D8))
            oval(50, 48, 68, 68, color(0xF5F8FD))
            oval(50, 50, 54, 48, color(0x2A3B66))
            oval(50, 53, 41, 38, color(0xF6C9A0))
            inside(ellipse(50, 53, 41, 38)) { pen in pen.oval(47, 34, 46, 18, color(0x5B3421), turn: -8) }
            eyes(9, 53, 5.5, 7)
            smile(61, 13, 3.4)
            curve((29, 45), (33, 32), (45, 29), .white.opacity(0.75), 3)
        case .ghost:
            background(0xB06CF0, 0x5A2AA8)
            var body = Path()
            body.move(to: CGPoint(x: 20, y: 90))
            body.addLine(to: CGPoint(x: 20, y: 48))
            body.addCurve(
                to: CGPoint(x: 80, y: 48), control1: CGPoint(x: 20, y: 6), control2: CGPoint(x: 80, y: 6))
            body.addLine(to: CGPoint(x: 80, y: 90))
            for x in [70.0, 50, 30] {
                body.addQuadCurve(to: CGPoint(x: x, y: 82), control: CGPoint(x: x + 5, y: 94))
                body.addQuadCurve(to: CGPoint(x: x - 10, y: 90), control: CGPoint(x: x - 5, y: 78))
            }
            context.fill(body, with: .color(color(0xFBF8FF)))
            eyes(13, 46, 10, 14)
            oval(50, 62, 11, 13, ink)
            oval(50, 66, 7, 5, color(0xFF6B81))
            oval(28, 57, 9, 6, color(0xFFB3C7))
            oval(72, 57, 9, 6, color(0xFFB3C7))
        case .alien:
            background(0x2E3F52, 0x0C1420)
            let skin = color(0x9BE15D)
            for side in [1.0, -1.0] {
                curve((50 + side * 12, 26), (50 + side * 16, 14), (50 + side * 25, 11), skin, 3.4)
                oval(50 + side * 26, 11, 9, 9, color(0xFF5E9C))
            }
            box(50, 101, 34, 34, 15, color(0x7BC144))
            var head = Path()
            head.move(to: CGPoint(x: 50, y: 90))
            head.addCurve(
                to: CGPoint(x: 50, y: 18), control1: CGPoint(x: 6, y: 68), control2: CGPoint(x: 4, y: 18))
            head.addCurve(
                to: CGPoint(x: 50, y: 90), control1: CGPoint(x: 96, y: 18), control2: CGPoint(x: 94, y: 68))
            context.fill(head, with: .color(skin))
            oval(34, 50, 19, 28, ink, turn: -28)
            oval(66, 50, 19, 28, ink, turn: 28)
            oval(37, 43, 6, 8, .white, turn: -28)
            oval(69, 43, 6, 8, .white, turn: 28)
            smile(73, 13, 3)
        case .octopus:
            background(0x35C4E8, 0x0B5FA8)
            let skin = color(0xFF6F61)
            for (x, end, dip) in [(24.0, 8.0, 94.0), (35, 25, 104), (50, 50, 106), (65, 75, 104), (76, 92, 94)] {
                curve((x, 58), (x + (end - x) * 0.2, dip), (end, 86), skin, 13)
            }
            oval(50, 45, 68, 62, skin)
            oval(32, 27, 8, 6, .white.opacity(0.45), turn: -35)
            eyes(14, 46, 12, 15)
            oval(25, 57, 9, 6, color(0xFFB0A3))
            oval(75, 57, 9, 6, color(0xFFB0A3))
            smile(59, 15, 4)
        case .penguin:
            background(0xBFEBFF, 0x6DB6E8)
            let coat = color(0x27304F)
            oval(50, 66, 78, 98, coat)
            oval(50, 92, 52, 56, .white)
            oval(38, 49, 31, 37, .white)
            oval(62, 49, 31, 37, .white)
            eyes(13, 46, 8.5, 10)
            shape([(43, 56), (57, 56), (50, 64)], color(0xFFA62B), soft: 4)
            box(50, 77, 66, 12, 6, color(0xE5484D))
            box(66, 87, 12, 22, 5, color(0xC93B40))
        case .lion:
            background(0x63D18C, 0x16845B)
            for i in 0..<12 {
                let angle = Double(i) * .pi / 6
                oval(50 + cos(angle) * 31, 53 + sin(angle) * 31, 25, 25, color(0xB4511E))
            }
            oval(50, 53, 62, 62, color(0xB4511E))
            for x in [29.0, 71.0] {
                oval(x, 30, 17, 17, color(0xFFC247))
                oval(x, 31, 9, 9, color(0xE88A3A))
            }
            oval(50, 55, 57, 54, color(0xFFC247))
            oval(50, 68, 29, 21, color(0xFFE9BF))
            eyes(13, 50, 7.5, 9)
            shape([(45, 60), (55, 60), (50, 65)], color(0x7A3414), soft: 3)
            muzzle(66)
        case .dino:
            background(0xFFE08A, 0xFF9F68)
            let skin = color(0x7A5BD6)
            for (x, y) in [(22.0, 40.0), (33, 24), (50, 17), (67, 24), (78, 40)] {
                let dx = (x - 50) * 0.34, dy = (y - 56) * 0.34
                shape([(x - dy * 0.6, y + dx * 0.6), (x + dy * 0.6, y - dx * 0.6), (x + dx, y + dy)], color(0xFFCF3F), soft: 4)
            }
            box(50, 100, 50, 34, 17, color(0x6A4BC6))
            oval(50, 50, 64, 56, skin)
            oval(50, 68, 72, 36, skin)
            oval(50, 72, 60, 24, color(0xA893F0))
            eyes(15, 47, 11, 13)
            oval(44, 62, 3.4, 3.4, ink)
            oval(56, 62, 3.4, 3.4, ink)
            curve((30, 71), (50, 85), (70, 71), ink, 2.6)
            shape([(40, 76.5), (45, 78), (42.5, 81)], .white, soft: 1.4)
            shape([(60, 76.5), (55, 78), (57.5, 81)], .white, soft: 1.4)
        case .bunny:
            background(0xA6E3D0, 0x3FA796)
            for side in [1.0, -1.0] {
                oval(50 + side * 15, 24, 19, 46, .white, turn: side * 9)
                oval(50 + side * 15, 25, 9, 33, color(0xFFB3C7), turn: side * 9)
            }
            box(50, 101, 50, 34, 17, .white)
            oval(50, 62, 66, 56, .white)
            eyes(15, 58, 8, 10)
            oval(27, 69, 10, 7, color(0xFFC9D6))
            oval(73, 69, 10, 7, color(0xFFC9D6))
            shape([(47, 67), (53, 67), (50, 70)], color(0xFF7F9E), soft: 3)
            box(50, 80, 9, 9, 2, color(0xF3F5F7))
            line([(50, 77), (50, 84)], color(0xC9D1D8), 1)
            muzzle(71)
        }
    }
}
