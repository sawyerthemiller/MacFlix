import SwiftUI
import WebKit

enum Theme {
    static let bg = Color(red: 0.055, green: 0.055, blue: 0.07)
    static let card = Color(red: 0.115, green: 0.115, blue: 0.14)
    static let panel = Color(red: 0.085, green: 0.085, blue: 0.105)
    static let accent = Color(red: 0.90, green: 0.07, blue: 0.13)
    static let dim = Color.white.opacity(0.62)
    static let gutter: CGFloat = 52
    /// Height of the bar across the top of every screen; the window buttons are centred in it.
    static let header: CGFloat = 80
    /// The darkening laid over the app behind a floating card.
    static let scrim = Color.black.opacity(0.62)
    static let panelRadius: CGFloat = 16

    /// Roboto, the typeface of all the app's text, from the three files in `Resources/Fonts`
    /// (`ATSApplicationFontsPath` in Info.plist loads them). In-between weights take the nearest
    /// one. Only SF Symbols keep the system font.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        switch weight {
        case .bold, .heavy, .black: .custom("Roboto-Bold", fixedSize: size)
        case .medium, .semibold: .custom("Roboto-Medium", fixedSize: size)
        default: .custom("Roboto-Regular", fixedSize: size)
        }
    }

    // Motion: one of each kind, so the same sort of change always moves the same way.
    /// Highlights that follow the pointer.
    static let hover = Animation.easeOut(duration: 0.15)
    /// Things changing place or size: tabs, sections folding, list entries, the pill highlight.
    static let shift = Animation.easeInOut(duration: 0.22)
    /// Layers arriving and leaving: the show popup, Settings, notices, the player, the toast.
    static let appear = Animation.easeOut(duration: 0.22)
    /// Things that grow, flip or open with a little bounce: cards, switches, search, rating.
    static let pop = Animation.spring(response: 0.28, dampingFraction: 0.8)
    /// Content fading in or out in place: pictures, the Skip button.
    static let fade = Animation.easeInOut(duration: 0.2)
    /// The header's pills: one sliding, stretching or making room, and the highlight inside one.
    static let glide = Animation.timingCurve(0.4, 0, 0.2, 1, duration: glideLength)
    static let glideLength = 0.3
    /// The highlight tipping into a glide, then coming level: together as long as the glide.
    static let lean = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.1)
    static let settle = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.2)
}

extension AnyTransition {
    /// How a floating card arrives and leaves: a slight grow, with a fade.
    static let card = AnyTransition.scale(scale: 0.95).combined(with: .opacity)
}

extension View {
    /// The look every floating card shares: the show popup, Settings and notices.
    func panel() -> some View {
        background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous).strokeBorder(Color.white.opacity(0.1)))
            .shadow(color: .black.opacity(0.6), radius: 40, y: 18)
    }
}

/// The app's loading spinner: a ring of Netflix-red dots with a bright one chasing round.
/// Drawn by SwiftUI itself, so it always shows and spins (AppKit's spinner sometimes didn't).
struct Spinner: View {
    var size: CGFloat = 28

    private let dots = 8

    var body: some View {
        TimelineView(.animation) { context in
            let lead = context.date.timeIntervalSinceReferenceDate * Double(dots)   // one turn a second
            ZStack {
                ForEach(0..<dots, id: \.self) { i in
                    // How far this dot trails the lead one, 0 (lead) up to just under 1.
                    let behind = (lead - Double(i)).truncatingRemainder(dividingBy: Double(dots)) / Double(dots)
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: size * 0.22, height: size * 0.22)
                        .opacity(1 - behind * 0.8)
                        .scaleEffect(1 - behind * 0.35)
                        .offset(y: -size * 0.39)
                        .rotationEffect(.degrees(Double(i) / Double(dots) * 360))
                }
            }
            .frame(width: size, height: size)
        }
        .accessibilityLabel("Loading")
    }
}

/// The fold marker next to a title: v when open, < when folded.
struct Caret: View {
    let collapsed: Bool

    var body: some View {
        Image(systemName: collapsed ? "chevron.left" : "chevron.down")
            .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.dim)
            .frame(width: 14)
    }
}

/// A small capitalised heading with a rule under it, for titled lists and settings sections.
/// Give it `collapsed` to show a fold marker after the title.
struct SectionHeading: View {
    let title: String
    var collapsed: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title.uppercased()).font(Theme.font(10.5, .bold)).kerning(0.8).foregroundStyle(Theme.dim)
                if let collapsed { Caret(collapsed: collapsed) }
            }
            Rectangle().fill(Color.white.opacity(0.16)).frame(height: 1)
        }
    }
}

/// One editable line with an x at its right end that removes it.
struct EntryField: View {
    @Binding var text: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField("Row title", text: $text).textFieldStyle(.plain).font(Theme.font(13))
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.dim)
                    .frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 5)
        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
    }
}

/// Put inside a scroll area's content to soften its scrollbar: the square-cornered track
/// macOS adds when the pointer is over the bar is left undrawn where AppKit allows, and the
/// whole bar is clipped to rounded ends where it doesn't.
struct SoftScrollbar: NSViewRepresentable {
    final class Scroller: NSScroller {
        override class var isCompatibleWithOverlayScrollers: Bool { true }
        override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
        // Whatever macOS still draws for the track is clipped to a fully rounded shape.
        override func layout() {
            super.layout()
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.cornerRadius = min(bounds.width, bounds.height) / 2
        }
    }

    /// Room above and below the scrollbar, for macOS 13 and older; see `scrollbarInset`.
    var inset: CGFloat = 0

    final class Marker: NSView {
        var inset: CGFloat = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let scroll = self.enclosingScrollView, !(scroll.verticalScroller is Scroller) else { return }
                if #unavailable(macOS 14.0) { scroll.scrollerInsets = NSEdgeInsets(top: self.inset, left: 0, bottom: self.inset, right: 0) }
                let scroller = Scroller()
                scroller.scrollerStyle = .overlay
                scroll.verticalScroller = scroller
            }
        }
    }

    func makeNSView(context: Context) -> Marker {
        let marker = Marker()
        marker.inset = inset
        return marker
    }
    func updateNSView(_ view: Marker, context: Context) {}
}

/// Put inside a vertical scroll area's content (via `noSideways()`) to hold it still sideways:
/// whenever the area's view shifts left or right, for whatever reason, it is put straight back
/// before anything is drawn. Up and down is untouched.
struct NoSideways: NSViewRepresentable {
    final class Marker: NSView {
        private var watching: NSObjectProtocol?
        private var holding = false
        /// Where the view rests sideways; 0 unless the scroll view itself insists otherwise.
        private var rest: CGFloat = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let watching { NotificationCenter.default.removeObserver(watching) }
            watching = nil
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.watching == nil, let clip = self.enclosingScrollView?.contentView else { return }
                clip.postsBoundsChangedNotifications = true
                self.watching = NotificationCenter.default.addObserver(
                    forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [weak self, weak clip] _ in
                    MainActor.assumeIsolated { if let self, let clip { self.hold(clip) } }
                }
            }
        }

        private func hold(_ clip: NSClipView) {
            // Putting it back reports a change of its own, hence the guard against re-entering.
            guard !holding, abs(clip.bounds.origin.x - rest) > 0.01 else { return }
            holding = true
            clip.setBoundsOrigin(NSPoint(x: rest, y: clip.bounds.origin.y))
            // If the scroll view won't accept that spot, wherever it settled is its resting place.
            rest = clip.bounds.origin.x
            holding = false
        }

        deinit { if let watching { NotificationCenter.default.removeObserver(watching) } }
    }

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) {}
}

extension View {
    func softScrollbar(inset: CGFloat = 0) -> some View { background(SoftScrollbar(inset: inset).frame(width: 0, height: 0)) }
    func noSideways() -> some View { background(NoSideways().frame(width: 0, height: 0)) }
}

/// Cached remote image that fills whatever frame its parent gives it.
struct RemoteImage: View {
    let url: URL?
    let contentMode: ContentMode
    let alignment: Alignment
    /// Longest side to decode at, in pixels.
    let maxPixel: Int
    /// The picture on show and the address it came from. It stays up while a new address loads.
    @State private var shown: (url: URL, image: NSImage)?

    init(url: URL?, contentMode: ContentMode = .fill, alignment: Alignment = .center, maxPixel: Int = 720) {
        self.url = url
        self.contentMode = contentMode
        self.alignment = alignment
        self.maxPixel = maxPixel
        // A picture already in memory is there from the first frame, so a card coming back
        // on screen is drawn once, complete, instead of empty and then again with its picture.
        _shown = State(initialValue: url.flatMap { url in ImageStore.inMemory(url, maxPixel: maxPixel).map { (url, $0) } })
    }

    var body: some View {
        Color.clear
            .overlay(alignment: alignment) {
                if let image = shown?.image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: contentMode)
                }
            }
            .clipped()
            .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { shown = nil; return }
        guard shown?.url != url else { return }
        if let image = ImageStore.inMemory(url, maxPixel: maxPixel) { shown = (url, image); return }
        guard let image = await ImageStore.load(url, maxPixel: maxPixel), !Task.isCancelled else { return }
        withAnimation(Theme.fade) { shown = (url, image) }
    }
}

/// A header that stretches to fill the gap when its scroll view bounces past the top.
/// `content` gets how much taller than normal it is (1 at rest), for zooming a picture to match:
/// a picture filled by width can be much taller than the header, and growing the header alone
/// only uncovered more of its cut-off bottom, so a normal bounce never visibly stretched it.
struct StretchyHeader<Content: View>: View {
    let height: CGFloat
    let space: String
    @ViewBuilder var content: (_ stretch: CGFloat) -> Content

    var body: some View {
        GeometryReader { geo in
            let pull = max(0, geo.frame(in: .named(space)).minY)
            content((height + pull) / height)
                .frame(width: geo.size.width, height: height + pull)
                .clipped()
                .offset(y: -pull)
        }
        .frame(height: height)
    }
}

/// Hosts an existing WKWebView inside SwiftUI.
struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct PillButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(15, .semibold))
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .background(prominent ? Color.white : Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

/// One option in a row of pills (seasons, settings choices).
/// A row of pills with one selected. The white highlight is a single shape behind the row.
/// On a change it glides to the new pill in one motion, its front edge running ahead of its
/// back edge so it stretches on the way, and it is hidden where it crosses the gaps. Its place
/// is read from the pills' own layout each time the row is drawn, so it stays glued to its
/// pill while anything around the row moves.
struct PillPicker<Item: Identifiable & Equatable>: View {
    let items: [Item]
    let selected: Item?
    let title: (Item) -> String
    let select: (Item) -> Void
    /// The pill the highlight is on (or heading to), the one it left, and how far along it is:
    /// `travel` counts moves, and the part past `start` is the progress of the current one.
    @State private var reached: Item.ID?
    @State private var left: Item.ID?
    @State private var start = 0.0
    @State private var travel = 0.0

    init(items: [Item], selected: Item?, title: @escaping (Item) -> String, select: @escaping (Item) -> Void) {
        self.items = items
        self.selected = selected
        self.title = title
        self.select = select
        _reached = State(initialValue: selected?.id)
    }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items) { item in
                Button { select(item) } label: {
                    Text(title(item)).font(Theme.font(13, .semibold))
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .foregroundStyle(item == selected ? Color.black : Color.white)
                        .animation(Theme.shift, value: selected?.id)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .contentShape(Capsule())
                        .anchorPreference(key: PillBounds<Item.ID>.self, value: .bounds) { [item.id: $0] }
                }
                .buttonStyle(.plain)
            }
        }
        .backgroundPreferenceValue(PillBounds<Item.ID>.self) { bounds in
            GeometryReader { geo in
                let frames = bounds.mapValues { geo[$0] }
                if let id = reached, let target = frames[id] {
                    PillGlide(from: left.flatMap { frames[$0] } ?? target, to: target, start: start, travel: travel).fill(.white)
                        .animation(Theme.shift, value: travel)
                        // Only shows through the pills themselves, so it passes behind the gaps.
                        .mask(alignment: .topLeading) {
                            ZStack(alignment: .topLeading) {
                                ForEach(items) { item in
                                    if let f = frames[item.id] {
                                        Capsule().frame(width: f.width, height: f.height).offset(x: f.minX, y: f.minY)
                                    }
                                }
                            }
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                        }
                }
            }
            // Animations running around the row (a settings section folding, say) stay out of
            // the highlight; only its own glide above animates it.
            .transaction { $0.animation = nil }
        }
        .onChanged(of: selected?.id) { _, new in
            left = reached
            reached = new
            start = travel
            travel += 1
        }
    }
}

/// The highlight on its way from one pill to another. Both edges set off at once; the edge
/// facing the new pill starts fast and the other starts slow, so the shape stretches and
/// then gathers itself.
private struct PillGlide: Shape {
    var from: CGRect
    var to: CGRect
    var start: Double
    var travel: Double

    var animatableData: Double {
        get { travel }
        set { travel = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let t = CGFloat(min(1, max(0, travel - start)))
        let ahead = 1 - pow(1 - t, 3), behind = t * t
        let right = to.midX >= from.midX
        let minX = from.minX + (to.minX - from.minX) * (right ? behind : ahead)
        let maxX = from.maxX + (to.maxX - from.maxX) * (right ? ahead : behind)
        let minY = from.minY + (to.minY - from.minY) * t, height = from.height + (to.height - from.height) * t
        return Path(roundedRect: CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: height), cornerRadius: height / 2)
    }
}

private struct PillBounds<ID: Hashable>: PreferenceKey {
    static var defaultValue: [ID: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [ID: Anchor<CGRect>], nextValue: () -> [ID: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

/// An on/off switch in the app's own style.
struct PillSwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        Button { withAnimation(Theme.pop) { isOn.toggle() } } label: {
            Capsule().fill(isOn ? Theme.accent : Color.white.opacity(0.18))
                .frame(width: 44, height: 26)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(.white).frame(width: 20, height: 20).padding(3)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A round tick box: an empty ring when off, filled red with a white dot in the middle when on.
struct RadioTick: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { withAnimation(Theme.pop) { isOn.toggle() } } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(isOn ? Theme.accent : Color.clear)
                    Circle().strokeBorder(isOn ? Theme.accent : Color.white.opacity(0.45), lineWidth: 1.5)
                    Circle().fill(.white).frame(width: 8, height: 8)
                        .scaleEffect(isOn ? 1 : 0.3).opacity(isOn ? 1 : 0)
                }
                .frame(width: 20, height: 20)
                Text(title).font(Theme.font(14)).foregroundStyle(isOn ? Color.white : Theme.dim)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct CircleButton: View {
    let icon: String
    var active = false
    var glyph: CGFloat = 14
    var help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: glyph, weight: .semibold))
                .frame(width: 38, height: 38)
                .foregroundStyle(active ? Color.black : Color.white)
                .background(active ? Color.white : Color.black.opacity(0.35), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(hover || active ? 0.95 : 0.5), lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

struct MetaLine: View {
    let video: Video
    var body: some View {
        HStack(spacing: 10) {
            if let m = video.matchScore {
                Text("\(m)% Match").foregroundStyle(Color(red: 0.27, green: 0.83, blue: 0.42)).font(Theme.font(13, .semibold))
            }
            if let y = video.year { Text(String(y)) }
            if let m = video.maturity {
                Text(m).font(Theme.font(11, .semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.5)))
            }
            if let s = video.seasonsLabel, video.isShow { Text(s) } else if let r = video.runtimeLabel { Text(r) }
        }
        .font(Theme.font(13))
        .foregroundStyle(Color.white.opacity(0.85))
    }
}

/// A title's card. It doesn't watch the app model: what it shows is read once by the screen
/// that makes it, so a card is only redrawn when its own artwork, list state or progress
/// setting changes, not whenever anything anywhere in the app does.
/// Whether a scroll is moving anywhere in the app. Cards ignore the pointer meanwhile: as
/// they slide under a still pointer, each one would otherwise grow and fade its way past.
@MainActor
final class ScrollActivity: ObservableObject {
    static let shared = ScrollActivity()
    @Published private(set) var active = false
    private var settle: DispatchWorkItem?

    private init() {
        // Trackpad momentum keeps sending scroll events, so this stays on until it coasts to a stop.
        // Lives as long as the app, so the monitor is never removed.
        _ = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.scrolled()
            return event
        }
    }

    private func scrolled() {
        if !active { active = true }
        settle?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.active = false }
        settle = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }
}

struct CardView: View {
    let video: Video
    let rank: Int?
    let art: Art
    let inList: Bool
    let showProgress: Bool
    /// For the card's actions only; never read while drawing.
    let model: AppModel
    @State private var pointerInside = false
    @ObservedObject private var scroll = ScrollActivity.shared
    private var hover: Bool { pointerInside && !scroll.active }

    init(video: Video, rank: Int? = nil, model: AppModel) {
        self.video = video
        self.rank = rank
        self.model = model
        art = model.artFor(video)
        inList = model.inList(video)
        showProgress = !model.hideProgress
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let u = art.boxart ?? art.backdrop {
                RemoteImage(url: u).background(Theme.card)
            } else {
                LinearGradient(colors: [Theme.card, Color(red: 0.2, green: 0.08, blue: 0.11)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Text(video.title).font(Theme.font(14, .semibold)).multilineTextAlignment(.center).padding(12))
            }
            if hover {
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                // Leaves room for the play button laid over the card below.
                Text(video.title).font(Theme.font(12, .semibold)).lineLimit(1)
                    .frame(height: 30).padding(.leading, 48).padding([.trailing, .bottom], 10)
            }
            if let p = video.progress, showProgress {
                Color.white.opacity(0.3).frame(height: 3)
                    .overlay { Theme.accent.scaleEffect(x: p, y: 1, anchor: .leading) }
            }
            if let rank {
                // Flush in the corner, sized to cover the "TOP 10" tag baked into the art.
                Text("\(rank)").font(Theme.font(15, .heavy))
                    .frame(width: 34, height: 38)
                    // Only the inner corner is round; the others lie outside the card, which cuts them off.
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.accent).padding([.top, .leading], -8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(hover ? 0.55 : 0.06)))
        .shadow(color: .black.opacity(hover ? 0.6 : 0), radius: hover ? 14 : 0, y: hover ? 8 : 0)
        // A tap handler, not a Button: SwiftUI buttons are costly to create, and one around
        // every card made rows stutter as they scrolled into view (measured: 20 to 38 late
        // frames in a 12 second scroll with buttons, 0 to 2 without).
        .onTapGesture { model.openDetail(video) }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(video.title)
        // A real button, since it only exists while the card is hovered: it plays straight
        // away instead of opening the info card.
        .overlay(alignment: .bottomLeading) {
            if hover && video.playable {
                Button { model.play(video) } label: {
                    // Same height as the title's line beside it, so the two share a centre line.
                    Image(systemName: "play.circle.fill").font(.system(size: 26)).frame(width: 30, height: 30).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(10)
            }
        }
        .scaleEffect(hover ? 1.05 : 1)
        .zIndex(hover ? 1 : 0)
        .animation(Theme.pop, value: hover)
        .onHover { pointerInside = $0 }
        .contextMenu {
            Button("Play") { model.play(video) }
            Button(inList ? "Remove from My List" : "Add to My List") { model.toggleMyList(video) }
            Button("More Info") { model.openDetail(video) }
        }
    }
}

struct RowView: View {
    let tab: AppModel.Tab
    let row: Row
    @EnvironmentObject var model: AppModel

    private var ranked: Bool { ["mostWatched", "topTen"].contains(row.context) }
    /// Remembered by title, because Netflix gives a row a new id every session.
    private var collapsed: Bool { model.collapsed.contains(row.title) }
    /// Whether the row is near the screen, so its cards are built.
    @State private var near = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Theme.shift) { model.toggleCollapsed(row.title) }
            } label: {
                HStack(spacing: 8) {
                    Text(row.title).font(Theme.font(18, .bold))
                    Caret(collapsed: collapsed)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .trailing) {
                // Adds this row's title to Custom Hiding in Settings.
                Button { withAnimation(Theme.shift) { model.hideRow(titled: row.title) } } label: {
                    Image(systemName: "trash").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
                        .frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Hide this row")
                .offset(x: 26)
            }
            .padding(.horizontal, Theme.gutter)
            .zIndex(1)   // the card strip reaches up behind the title, which must stay clickable
            if !collapsed {
                // Always exactly this tall, built or not, so the page's height is known up front.
                // A lazy stack had to guess the height of rows it hadn't built, and fixing the
                // guesses mid-scroll made the bottom jump and ate the bounce at the top.
                Group {
                    if near { cards } else { Color.clear }
                }
                .frame(height: Self.cardsHeight)
                .onGeometryChanged(for: Bool.self) { [reach] geo in
                    let f = geo.frame(in: .named("browse"))
                    return f.maxY > -600 && f.minY < reach
                } action: { near = $0 }
                .transition(.opacity)
            }
        }
        .padding(.bottom, collapsed ? 18 : 14)
    }

    /// The card strip plus its padding above and below.
    static let cardsHeight: CGFloat = 252 * 9 / 16 + 28
    /// How far the strip reaches past its own space, over the titles above and below, so a
    /// hovered card's shadow fades out instead of being cut off in a straight line.
    private static let shadowAbove: CGFloat = 20, shadowBelow: CGFloat = 34
    /// How far below the top of the window a row still counts as near: the tallest screen, plus
    /// some room so cards are built just before they scroll in.
    private let reach = (NSScreen.screens.map(\.frame.height).max() ?? 1600) + 600

    private var cards: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                if let videos = row.videos {
                    ForEach(Array(videos.enumerated()), id: \.element.id) { i, v in
                        CardView(video: v, rank: ranked ? i + 1 : nil, model: model).frame(width: 252)
                    }
                } else {
                    ForEach(0..<7, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card)
                            .frame(width: 252, height: 252 * 9 / 16)
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 14 + Self.shadowAbove)
            .padding(.bottom, 14 + Self.shadowBelow)
        }
        .mask(RowEdges(top: 14 + Self.shadowAbove, bottom: 14 + Self.shadowBelow, radius: 8))
        .padding(.top, -Self.shadowAbove)
        .padding(.bottom, -Self.shadowBelow)
        // Only rows near the screen are built, so this is what loads a row; folded rows load nothing.
        .task(id: row.videos == nil) { model.loadRow(tab, row.id) }
    }
}

/// Clips a scrolling row so cards leaving at the sides are cut along a curve that matches
/// their own corners, like ( and ). Above and below the cards the full height stays visible,
/// so a hovered card can grow and cast its shadow, fading out towards the side edges.
struct RowEdges: View {
    let top: CGFloat
    let bottom: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous).padding(.top, top).padding(.bottom, bottom)
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 32)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 32)
            }
            .padding(.horizontal, radius)
        }
    }
}

struct VideoGrid: View {
    let videos: [Video]
    @EnvironmentObject var model: AppModel

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 12)], spacing: 22) {
            ForEach(videos) { CardView(video: $0, model: model) }
        }
        .padding(.horizontal, Theme.gutter)
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    var message: String = ""
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 40, weight: .light)).foregroundStyle(Theme.dim)
            Text(title).font(Theme.font(19, .semibold))
            if !message.isEmpty {
                Text(message).font(Theme.font(13)).foregroundStyle(Theme.dim).multilineTextAlignment(.center).frame(maxWidth: 420)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 120)
    }
}
