import AppKit
import SwiftUI

/// Paints the window's close, minimise and zoom buttons in the app's red. The real buttons
/// stay and do all the work (clicks, the zoom button's tiling menu, accessibility); each gets
/// a red disc laid over it, the same 12-point circle macOS draws, which lets clicks through.
@MainActor
enum WindowLights {
    static func apply(to window: NSWindow) {
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0) }
        guard buttons.count == 3, !buttons[0].subviews.contains(where: { $0 is Light }) else { return }
        let group = Group()
        for (button, symbol) in zip(buttons, ["xmark", "minus", nil]) {
            let light = Light(symbol: symbol, group: group)
            light.frame = button.bounds
            light.autoresizingMask = [.width, .height]
            button.addSubview(light)
            group.lights.add(light)
        }
    }

    /// Hovering any of the three shows the symbols on all of them, like macOS does.
    @MainActor
    final class Group {
        /// Held weakly; each light holds the group, so it lives exactly as long as they do.
        let lights = NSHashTable<Light>.weakObjects()
        private(set) var hovering = false
        private var inside = 0
        private var leave: DispatchWorkItem?

        func entered() {
            inside += 1
            leave?.cancel()
            set(true)
        }

        func exited() {
            inside = max(0, inside - 1)
            guard inside == 0 else { return }
            // A short grace period, so crossing the gap between two buttons doesn't flicker.
            let item = DispatchWorkItem { [weak self] in self?.set(false) }
            leave = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
        }

        private func set(_ on: Bool) {
            guard on != hovering else { return }
            hovering = on
            lights.allObjects.forEach { $0.needsDisplay = true }
        }
    }

    final class Light: NSView {
        private static let red = NSColor(Theme.accent)
        /// The symbol shown on hover; nil for the zoom button, which picks its arrows by state.
        private let symbol: String?
        private let group: Group

        init(symbol: String?, group: Group) {
            self.symbol = symbol
            self.group = group
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }

        override func mouseEntered(with event: NSEvent) { group.entered() }
        override func mouseExited(with event: NSEvent) { group.exited() }

        override func draw(_ dirtyRect: NSRect) {
            // A hair wider than macOS's own 12-point disc, so none of its colour shows at the edge.
            let disc = NSRect(x: bounds.midX - 6.25, y: bounds.midY - 6.25, width: 12.5, height: 12.5)
            Self.red.setFill()
            NSBezierPath(ovalIn: disc).fill()
            let ring = NSBezierPath(ovalIn: disc.insetBy(dx: 0.25, dy: 0.25))
            ring.lineWidth = 0.5
            NSColor.black.withAlphaComponent(0.2).setStroke()
            ring.stroke()

            guard group.hovering else { return }
            let full = window?.styleMask.contains(.fullScreen) == true
            let name = symbol ?? (full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            let config = NSImage.SymbolConfiguration(pointSize: 7, weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.black]))
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
            let size = image.size
            // The minus sits half a point low in its image; lifted so it's centred like the others.
            let lift: CGFloat = name == "minus" ? 0.5 : 0
            // The plain draw(in:) drew nothing for a symbol; this form does.
            image.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2 + lift, width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: 0.6)
        }
    }
}
