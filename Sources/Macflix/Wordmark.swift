import SwiftUI
import CoreText

/// The MACFLIX wordmark: tall, narrow white capitals outlined in black, with a solid black
/// shadow dropping down and to the left. The tops sit on a straight line and the bottoms
/// follow an arch, so the letters grow taller toward both ends.
struct Wordmark: View {
    /// Height of the whole mark.
    var size: CGFloat = 30

    private var outline: CGFloat { max(0.6, size * 0.022) }
    private var depth: CGFloat { size * 0.085 }
    /// Width of the whole mark, outline and shadow included.
    var width: CGFloat { size * WordmarkShape.aspect + depth + outline * 2 }

    var body: some View {
        let layers = max(2, Int(depth / 0.5))
        ZStack {
            ForEach(1...layers, id: \.self) { i in
                let d = depth * CGFloat(i) / CGFloat(layers)
                solid.offset(x: -d, y: d)
            }
            solid
            WordmarkShape().fill(.white)
        }
        .frame(width: size * WordmarkShape.aspect, height: size)
        .padding(.leading, depth + outline).padding(.bottom, depth + outline).padding([.top, .trailing], outline)
        .drawingGroup()
        .accessibilityLabel("MacFlix")
    }

    /// The letters in black, fattened by the outline.
    private var solid: some View {
        WordmarkShape().fill(.black)
            .overlay(WordmarkShape().stroke(.black, style: StrokeStyle(lineWidth: outline * 2, lineJoin: .miter)))
    }
}

/// The letters as one outline, bent so the bottom edge arches.
struct WordmarkShape: Shape {
    /// How much taller the end letters are than the middle one.
    private static let arch: CGFloat = 0.26

    /// The straight letters and their bounds, built once.
    private static let letters: (path: CGPath, box: CGRect) = {
        let font = CTFontCreateWithName("DINCondensed-Bold" as CFString, 200, nil)
        let text = NSAttributedString(string: "MACFLIX", attributes: [.font: font, .kern: 14])
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(CTLineCreateWithAttributedString(text)) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count), spots = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &spots)
            for (glyph, spot) in zip(glyphs, spots) {
                if let outline = CTFontCreatePathForGlyph(font, glyph, nil) {
                    path.addPath(outline, transform: CGAffineTransform(translationX: spot.x, y: spot.y))
                }
            }
        }
        return (path, path.boundingBoxOfPath)
    }()

    /// Width over height of the finished mark.
    static let aspect = letters.box.width / (letters.box.height * (1 + arch))

    func path(in rect: CGRect) -> Path {
        let box = Self.letters.box
        // Each point keeps its place across the word; its distance from the top is stretched
        // by how far it is from the middle.
        func bend(_ p: CGPoint) -> CGPoint {
            let u = (p.x - box.minX) / box.width, t = 2 * u - 1
            let down = (box.maxY - p.y) / box.height * (1 + Self.arch * t * t) / (1 + Self.arch)
            return CGPoint(x: rect.minX + u * rect.width, y: rect.minY + down * rect.height)
        }
        var out = Path()
        Self.letters.path.applyWithBlock { e in
            let p = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: out.move(to: bend(p[0]))
            case .addLineToPoint: out.addLine(to: bend(p[0]))
            case .addQuadCurveToPoint: out.addQuadCurve(to: bend(p[1]), control: bend(p[0]))
            case .addCurveToPoint: out.addCurve(to: bend(p[2]), control1: bend(p[0]), control2: bend(p[1]))
            case .closeSubpath: out.closeSubpath()
            @unknown default: break
            }
        }
        return out
    }
}
