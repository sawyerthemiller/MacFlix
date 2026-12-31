import SwiftUI

// The header's pills, brought over from LeopardUI (Serious's copy): the frosted glass, the
// highlight that glides and tilts between tabs, and icons that each play a move of their own.

/// Sizes shared by every pill in the header, so they all come out the same height.
enum NavPill {
    static let icon: CGFloat = 23
    /// Room above and below an item; with the icon this makes the highlight's height.
    static let itemPadding: CGFloat = 13
    static let itemHeight = icon + itemPadding * 2
    /// Space between a pill's edge and its highlight.
    static let margin: CGFloat = 7
    /// How far the highlight reaches past its item at each side.
    static let overhang: CGFloat = 4
    static let height = itemHeight + margin * 2
}

extension View {
    /// Leopard's glass behind this view: the blurred backdrop, a tint, a sheen and a fine edge.
    func frostedGlass<S: InsettableShape>(_ shape: S) -> some View {
        clipShape(shape)
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(Theme.bg.opacity(0.6))
                    shape.fill(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .bottom))
                    shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
                }
            }
    }

    /// Puts a header item (or a row of them) in its frosted pill.
    func navPill() -> some View {
        padding(.horizontal, NavPill.margin + NavPill.overhang)
            .frame(height: NavPill.height)
            .frostedGlass(Capsule())
    }
}

/// The app's sections as a pill of icons. The highlight glides to the picked one, leaning into
/// the move; clicking the current one again just replays its icon.
struct TabPill: View {
    @Binding var selection: AppModel.Tab
    /// Whether going from one section to another makes the whole pill change place.
    let slides: (AppModel.Tab, AppModel.Tab) -> Bool
    /// The section that's lit up. It trails `selection` while the pill is sliding, so the
    /// highlight only sets off once the pill has come to rest.
    @State private var lit: AppModel.Tab
    /// When the pill's latest slide ends.
    @State private var rests = Date.distantPast
    @State private var changed = Date.distantPast
    @State private var frames: [AppModel.Tab: CGRect] = [:]
    @State private var tilt = 0.0
    @State private var replays: [AppModel.Tab: Int] = [:]
    @State private var hovered: AppModel.Tab?

    init(selection: Binding<AppModel.Tab>, slides: @escaping (AppModel.Tab, AppModel.Tab) -> Bool) {
        _selection = selection
        self.slides = slides
        _lit = State(initialValue: selection.wrappedValue)
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppModel.Tab.allCases) { tab in
                let selected = selection == tab, isLit = lit == tab
                Button { if selected { replays[tab, default: 0] += 1 } else { selection = tab } } label: {
                    NavIcon(tab: tab, selected: isLit, replay: replays[tab] ?? 0)
                        .colorMultiply(isLit ? Theme.accent : .white)   // icons are drawn in white
                        // Dimmed as a whole (to match `Theme.dim`): see-through paint would show
                        // wherever an icon's strokes overlap.
                        .opacity(isLit || hovered == tab ? 1 : 0.62)
                        .animation(Theme.hover, value: hovered)
                        .animation(Theme.glide, value: isLit)
                        .frame(width: NavPill.icon, height: NavPill.icon)
                        .padding(.horizontal, 22).padding(.vertical, NavPill.itemPadding)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(GeometryReader { geo in
                    Color.clear.preference(key: TabFrames.self, value: [tab: geo.frame(in: .named("tabPill"))])
                })
                .onHover { inside in
                    if inside { hovered = tab } else if hovered == tab { hovered = nil }
                }
                .help(tab.rawValue)
                .accessibilityLabel(tab.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(alignment: .topLeading) {
            if let frame = frames[lit] {
                Capsule().fill(Theme.accent.opacity(0.18))
                    .frame(width: frame.width + NavPill.overhang * 2, height: frame.height)
                    .rotationEffect(.degrees(tilt))
                    .offset(x: frame.minX - NavPill.overhang, y: frame.minY)
                    .animation(Theme.glide, value: lit)
            }
        }
        .coordinateSpace(name: "tabPill")
        .onPreferenceChange(TabFrames.self) { frames = $0 }
        .onChanged(of: selection) { old, new in
            let now = Date()
            changed = now
            if slides(old, new) { rests = now + Theme.glideLength }
            let wait = rests.timeIntervalSince(now)
            guard wait > 0 else { lit = new; return }
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { if changed == now { lit = new } }
        }
        .onChanged(of: lit) { old, new in
            let tabs = AppModel.Tab.allCases
            guard let from = tabs.firstIndex(of: old), let to = tabs.firstIndex(of: new) else { return }
            withAnimation(Theme.lean) { tilt = to > from ? -15 : 15 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { withAnimation(Theme.settle) { tilt = 0 } }
        }
        .navPill()
    }
}

private struct TabFrames: PreferenceKey {
    static let defaultValue: [AppModel.Tab: CGRect] = [:]
    static func reduce(value: inout [AppModel.Tab: CGRect], nextValue: () -> [AppModel.Tab: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// A section's icon, drawn on a 24-unit grid. Picking the section, or clicking it again, plays
/// its move once: the play arrow darts forward, the TV's aerial wiggles while its screen
/// flickers, the clapperboard snaps shut, and the list writes itself out and ticks itself off.
private struct NavIcon: View {
    let tab: AppModel.Tab
    let selected: Bool
    let replay: Int
    /// When the current move began; nil at rest.
    @State private var started: Date?

    /// Room round the icon for moves that leave its box, since a canvas clips to its own.
    private static let bleed: CGFloat = 6
    private static let length = 0.65

    var body: some View {
        TimelineView(.animation(paused: started == nil)) { timeline in
            let t = started.map { min(Self.length, timeline.date.timeIntervalSince($0)) } ?? Self.length
            Canvas { context, size in
                context.translateBy(x: Self.bleed, y: Self.bleed)
                let unit = (size.width - Self.bleed * 2) / 24
                context.scaleBy(x: unit, y: unit)
                switch tab {
                case .home: play(context, t)
                case .shows: television(context, t)
                case .movies: clapper(context, t)
                case .myList: list(context, t)
                }
            }
            .padding(-Self.bleed)
        }
        // Only picking the section plays it, not the header first appearing.
        .onChanged(of: selected) { _, now in if now { run() } }
        .onChanged(of: replay) { _, _ in run() }
    }

    private func run() {
        let now = Date()
        started = now
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.length + 0.05) { if started == now { started = nil } }
    }

    private func play(_ base: GraphicsContext, _ t: Double) {
        var context = base
        let p = part(t, 0, Self.length)
        context.translateBy(x: 6 * sin(p * 2.5 * .pi) * (1 - p) * (1 - p), y: 0)
        var arrow = Path()
        arrow.addLines([CGPoint(x: 7.5, y: 5), CGPoint(x: 18.5, y: 12), CGPoint(x: 7.5, y: 19)])
        arrow.closeSubpath()
        context.fill(arrow, with: .color(.white))
        // The outline in the same colour is what rounds the corners.
        context.stroke(arrow, with: .color(.white), style: line(2))
    }

    private func television(_ context: GraphicsContext, _ t: Double) {
        let p = part(t, 0, Self.length)
        context.stroke(Path(roundedRect: CGRect(x: 3, y: 8, width: 18, height: 12), cornerRadius: 2), with: .color(.white), style: line(2))
        let glow = abs(sin(p * 3 * .pi)) * (1 - p)
        context.fill(Path(roundedRect: CGRect(x: 5.5, y: 10.5, width: 13, height: 7), cornerRadius: 0.8), with: .color(.white.opacity(glow)))
        var aerial = context
        turn(&aerial, 16 * sin(p * 6 * .pi) * (1 - p), about: CGPoint(x: 12, y: 8))
        var rods = Path()
        rods.addLines([CGPoint(x: 8, y: 3.5), CGPoint(x: 12, y: 7.5), CGPoint(x: 16, y: 3.5)])
        aerial.stroke(rods, with: .color(.white), style: line(2))
    }

    private func clapper(_ context: GraphicsContext, _ t: Double) {
        // Opens gently, shuts with a snap, then hops once from the knock.
        let open = easeOut(part(t, 0, 0.26)), shut = pow(part(t, 0.26, 0.1), 2), hop = sin(part(t, 0.36, 0.2) * .pi)
        var slate = Path(roundedRect: CGRect(x: 3, y: 9.8, width: 18, height: 10.7), cornerRadius: 2)
        slate.addRect(CGRect(x: 3, y: 9.8, width: 18, height: 2))   // square where the arm meets it
        context.fill(slate, with: .color(.white))
        var arm = context
        turn(&arm, -24 * (open - shut) - 4 * hop, about: CGPoint(x: 3.5, y: 8.6))
        // The arm's stripes: slanted blocks, cut to its rounded outline.
        arm.clip(to: Path(roundedRect: CGRect(x: 3, y: 4.2, width: 18, height: 4.4), cornerRadius: 1.2))
        for x in stride(from: -1.0, through: 19, by: 5) {
            var block = Path()
            block.addLines([CGPoint(x: x + 2.4, y: 4.2), CGPoint(x: x + 6, y: 4.2), CGPoint(x: x + 3.6, y: 8.6), CGPoint(x: x, y: 8.6)])
            block.closeSubpath()
            arm.fill(block, with: .color(.white))
        }
    }

    private func list(_ context: GraphicsContext, _ t: Double) {
        for (i, width) in [12.0, 12, 7].enumerated() {
            let p = easeOut(part(t, Double(i) * 0.08, 0.2)), y = 6 + Double(i) * 5
            var row = Path()
            row.move(to: CGPoint(x: 3.5 - 6 * (1 - p), y: y))
            row.addLine(to: CGPoint(x: 3.5 - 6 * (1 - p) + width, y: y))
            context.stroke(row, with: .color(.white.opacity(p)), style: line(2))
        }
        var tick = Path()
        tick.addLines([CGPoint(x: 13.5, y: 16.5), CGPoint(x: 16.3, y: 19.3), CGPoint(x: 21.5, y: 13.8)])
        let drawn = easeOut(part(t, 0.34, 0.28))
        if drawn > 0 { context.stroke(tick.trimmedPath(from: 0, to: drawn), with: .color(.white), style: line(2)) }
    }

    /// 0 to 1 over `duration` seconds from `start`, held at either end.
    private func part(_ t: Double, _ start: Double, _ duration: Double) -> Double { min(max((t - start) / duration, 0), 1) }
    private func easeOut(_ p: Double) -> Double { 1 - pow(1 - p, 3) }
    private func line(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }

    private func turn(_ context: inout GraphicsContext, _ degrees: Double, about point: CGPoint) {
        context.translateBy(x: point.x, y: point.y)
        context.rotate(by: .degrees(degrees))
        context.translateBy(x: -point.x, y: -point.y)
    }
}
