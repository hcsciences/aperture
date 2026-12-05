import ApertureKit
import SwiftUI

/// The film-camera date stamp, drawn as a seven-segment LED readout: `'26 12  5`.
///
/// Drawn rather than set in a font, so it needs no font file and stays crisp at any size. A
/// scheduled post's stamp is outlined, unlit, until its date arrives (as on the web).
struct DateStampView: View {
    enum Style { case lit, outlined }

    var date: Date
    var height: CGFloat = 14
    var style: Style = .lit

    private var glyphs: [DateStamp.Glyph] { DateStamp.glyphs(for: date) }

    var body: some View {
        let layout = Self.layout(glyphs, height: height)
        Canvas { context, _ in
            context.concatenate(CGAffineTransform(a: 1, b: 0, c: -0.08, d: 1, tx: height * 0.08, ty: 0))
            for (glyph, x) in zip(glyphs, layout.offsets) {
                let path = Self.path(for: glyph, at: x, height: height)
                switch style {
                case .lit: context.fill(path, with: .color(Palette.stamp))
                case .outlined: context.stroke(path, with: .color(Palette.stamp), lineWidth: max(0.75, height / 18))
                }
            }
        }
        .frame(width: layout.width + height * 0.1, height: height)
        .shadow(color: style == .lit ? Palette.stamp.opacity(0.55) : .clear, radius: height * 0.25)
        .shadow(color: style == .lit ? Palette.stamp.opacity(0.3) : .clear, radius: height * 0.6)
        .accessibilityElement()
        .accessibilityLabel(DateStamp.spoken(for: date))
    }

    // MARK: Geometry

    private static func width(of glyph: DateStamp.Glyph, height h: CGFloat) -> CGFloat {
        switch glyph {
        case .digit, .blank: h * 0.58
        case .apostrophe: h * 0.16
        case .space: h * 0.22
        }
    }

    static func layout(_ glyphs: [DateStamp.Glyph], height: CGFloat) -> (offsets: [CGFloat], width: CGFloat) {
        let gap = height * 0.12
        var x: CGFloat = 0
        var offsets: [CGFloat] = []
        for glyph in glyphs {
            offsets.append(x)
            x += width(of: glyph, height: height) + gap
        }
        return (offsets, max(0, x - gap))
    }

    /// Segments a…g, clockwise from the top, then the middle.
    private static let digitSegments: [Int: String] = [
        0: "abcdef", 1: "bc", 2: "abged", 3: "abgcd", 4: "fgbc",
        5: "afgcd", 6: "afgedc", 7: "abc", 8: "abcdefg", 9: "abcdfg",
    ]

    private static func path(for glyph: DateStamp.Glyph, at x: CGFloat, height h: CGFloat) -> Path {
        let t = h * 0.14
        var path = Path()
        switch glyph {
        case .digit(let d):
            let w = width(of: glyph, height: h)
            for segment in digitSegments[d] ?? "" {
                path.addPath(Self.segment(segment, x: x, w: w, h: h, t: t))
            }
        case .apostrophe:
            path.addPath(vertical(x: x + t / 2, from: 0, to: h * 0.32, t: t))
        case .blank, .space:
            break
        }
        return path
    }

    private static func segment(_ name: Character, x: CGFloat, w: CGFloat, h: CGFloat, t: CGFloat) -> Path {
        let g = t * 0.12
        let left = x + t / 2, right = x + w - t / 2, mid = h / 2
        switch name {
        case "a": return horizontal(y: t / 2, from: left + g, to: right - g, t: t)
        case "g": return horizontal(y: mid, from: left + g, to: right - g, t: t)
        case "d": return horizontal(y: h - t / 2, from: left + g, to: right - g, t: t)
        case "f": return vertical(x: left, from: t / 2 + g, to: mid - g, t: t)
        case "b": return vertical(x: right, from: t / 2 + g, to: mid - g, t: t)
        case "e": return vertical(x: left, from: mid + g, to: h - t / 2 - g, t: t)
        case "c": return vertical(x: right, from: mid + g, to: h - t / 2 - g, t: t)
        default: return Path()
        }
    }

    private static func horizontal(y: CGFloat, from x0: CGFloat, to x1: CGFloat, t: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: x0, y: y))
            p.addLine(to: CGPoint(x: x0 + t / 2, y: y - t / 2))
            p.addLine(to: CGPoint(x: x1 - t / 2, y: y - t / 2))
            p.addLine(to: CGPoint(x: x1, y: y))
            p.addLine(to: CGPoint(x: x1 - t / 2, y: y + t / 2))
            p.addLine(to: CGPoint(x: x0 + t / 2, y: y + t / 2))
            p.closeSubpath()
        }
    }

    private static func vertical(x: CGFloat, from y0: CGFloat, to y1: CGFloat, t: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: x, y: y0))
            p.addLine(to: CGPoint(x: x + t / 2, y: y0 + t / 2))
            p.addLine(to: CGPoint(x: x + t / 2, y: y1 - t / 2))
            p.addLine(to: CGPoint(x: x, y: y1))
            p.addLine(to: CGPoint(x: x - t / 2, y: y1 - t / 2))
            p.addLine(to: CGPoint(x: x - t / 2, y: y0 + t / 2))
            p.closeSubpath()
        }
    }
}

#Preview {
    VStack(spacing: 24) {
        DateStampView(date: .now, height: 14)
        DateStampView(date: .now, height: 56)
        DateStampView(date: .now.addingTimeInterval(86_400 * 9), height: 28, style: .outlined)
    }
    .padding()
    .background(.black)
}
