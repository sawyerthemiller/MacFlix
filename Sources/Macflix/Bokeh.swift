import SwiftUI

/// Out-of-focus red lights drifting slowly over dark red, shown behind the rows of titles when
/// it's turned on in Settings. Every light is a layer with looping animations that macOS plays
/// by itself, so the app does no work per frame. Stands still when Reduce Motion is on.
struct BokehBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> BokehView { BokehView() }
    func updateNSView(_ view: BokehView, context: Context) {}
}

final class BokehView: NSView {
    private struct Light {
        enum Kind { case disc, glow, haze }
        let kind: Kind
        /// Where it sits, as a fraction of the window.
        let x, y: CGFloat
        let radius: CGFloat
        let opacity: Float
    }

    /// Laid out once per launch, back to front, so the lights don't jump to new places when the
    /// view is rebuilt.
    private static let lights: [Light] =
        scatter(.glow, columns: 4, rows: 2, radius: 90...170, opacity: 0.25...0.5)
        + scatter(.haze, columns: 4, rows: 3, radius: 24...44, opacity: 0.12...0.28)
        + scatter(.disc, columns: 6, rows: 4, radius: 14...62, opacity: 0.25...0.65)

    /// One light at a random spot in each cell of a grid, which keeps them from clumping.
    private static func scatter(_ kind: Light.Kind, columns: Int, rows: Int, radius: ClosedRange<CGFloat>, opacity: ClosedRange<Float>) -> [Light] {
        (0..<columns * rows).map { i in
            Light(kind: kind,
                  x: (CGFloat(i % columns) + .random(in: 0...1)) / CGFloat(columns),
                  y: (CGFloat(i / columns) + .random(in: 0...1)) / CGFloat(rows),
                  radius: .random(in: radius), opacity: .random(in: opacity))
        }
    }

    private static let pictures: [Light.Kind: CGImage] = [
        .disc: picture { context, box in
            context.setFillColor(CGColor(red: 1, green: 0.15, blue: 0.15, alpha: 0.88))
            context.fillEllipse(in: box.insetBy(dx: 2, dy: 2))
            context.setStrokeColor(CGColor(red: 1, green: 0.32, blue: 0.3, alpha: 0.9))
            context.setLineWidth(3)
            context.strokeEllipse(in: box.insetBy(dx: 3.5, dy: 3.5))
        },
        .glow: soft(red: 0.86, green: 0.02, blue: 0.02, core: 0.35),
        .haze: soft(red: 0.75, green: 0.4, blue: 0.45, core: 0.55)
    ].compactMapValues { $0 }

    /// A round light that's solid out to `core` of its radius and fades to nothing at the edge.
    private static func soft(red: CGFloat, green: CGFloat, blue: CGFloat, core: CGFloat) -> CGImage? {
        picture { context, box in
            let colors = [1, 0.45, 0].map { CGColor(red: red, green: green, blue: blue, alpha: $0) }
            guard let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [core, (1 + core) / 2, 1]) else { return }
            let middle = CGPoint(x: box.midX, y: box.midY)
            context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: box.width / 2,
                                       options: .drawsBeforeStartLocation)
        }
    }

    private static func picture(_ draw: (CGContext, CGRect) -> Void) -> CGImage? {
        let box = CGRect(x: 0, y: 0, width: 256, height: 256)
        guard let context = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw(context, box)
        return context.makeImage()
    }

    private let backdrop = CAGradientLayer()
    private let dots = BokehView.lights.map { light in
        let dot = CALayer()
        dot.contents = BokehView.pictures[light.kind]
        dot.bounds = CGRect(x: 0, y: 0, width: light.radius * 2, height: light.radius * 2)
        dot.opacity = light.opacity
        return dot
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        backdrop.type = .radial
        backdrop.colors = [CGColor(red: 0.25, green: 0.06, blue: 0.065, alpha: 1), CGColor(red: 0.15, green: 0.02, blue: 0.025, alpha: 1),
                           CGColor(red: 0.05, green: 0, blue: 0.007, alpha: 1)]
        backdrop.locations = [0, 0.5, 1]
        backdrop.startPoint = CGPoint(x: 0.5, y: 0.6)
        backdrop.endPoint = CGPoint(x: 1.15, y: 1.35)
        layer?.addSublayer(backdrop)
        dots.forEach { layer?.addSublayer($0) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = bounds
        for (dot, light) in zip(dots, Self.lights) {
            dot.position = CGPoint(x: light.x * bounds.width, y: light.y * bounds.height)
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for (dot, light) in zip(dots, Self.lights) {
            // Sideways, up and down, and brightness each keep their own time, so the pattern
            // never visibly repeats.
            sway(dot, "transform.translation.x", by: .random(in: 30...90), over: 12...26)
            sway(dot, "transform.translation.y", by: .random(in: 40...120), over: 12...26)
            let shine = CGFloat(light.opacity)
            loop(dot, "opacity", from: shine, to: shine * 0.45, over: 6...14)
        }
    }

    private func sway(_ dot: CALayer, _ key: String, by reach: CGFloat, over seconds: ClosedRange<Double>) {
        let way: CGFloat = Bool.random() ? 1 : -1
        loop(dot, key, from: -reach * way, to: reach * way, over: seconds)
    }

    /// Runs `key` back and forth for good, joining in at a random point of the loop.
    private func loop(_ dot: CALayer, _ key: String, from: CGFloat, to: CGFloat, over seconds: ClosedRange<Double>) {
        let move = CABasicAnimation(keyPath: key)
        move.fromValue = from
        move.toValue = to
        move.duration = .random(in: seconds)
        move.autoreverses = true
        move.repeatCount = .infinity
        move.isRemovedOnCompletion = false
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        move.timeOffset = .random(in: 0...move.duration * 2)
        // Slow enough that more frames than this wouldn't show, only cost.
        move.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        dot.add(move, forKey: key)
    }
}
