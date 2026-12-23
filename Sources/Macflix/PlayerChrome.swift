import SwiftUI

private func clock(_ ms: Double) -> String {
    let total = max(0, Int(ms / 1000))
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

/// The mini player's controls: stop, play or pause, and back to full size. They show while
/// the pointer is over the mini player or playback is paused.
struct MiniChrome: View {
    @ObservedObject var controller: WebController
    @EnvironmentObject var model: AppModel
    @State private var hover = false
    @State private var widthAtGrab: CGFloat?
    @State private var gripHover = false

    var body: some View {
        let shown = hover || controller.state.paused || widthAtGrab != nil
        ZStack {
            Color.black.opacity(shown ? 0.5 : 0.001)
            if controller.state.busy {
                Spinner(size: 18)
            }
            if shown {
                HStack(spacing: 14) {
                    button("xmark", "Stop") { model.closeWeb() }
                    button(controller.state.paused ? "play.fill" : "pause.fill", controller.state.paused ? "Play" : "Pause") { controller.togglePlay() }
                    button("pip.exit", "Full player") { model.setMini(false) }
                }
                .transition(.opacity)
            }
            // Drag the top left corner to resize; the card stays pinned to the bottom right.
            // The icon only shows while the pointer is on that corner.
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .bold))
                    .opacity(gripHover || widthAtGrab != nil ? 1 : 0)
                    .frame(width: 30, height: 30).contentShape(Rectangle())
                    .onHover { inside in withAnimation(Theme.hover) { gripHover = inside } }
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { drag in
                            let from = widthAtGrab ?? model.miniWidth
                            widthAtGrab = from
                            let grow = max(-drag.translation.width, -drag.translation.height * 16 / 9)
                            model.miniResize.draft = min(max(from + grow, AppModel.miniWidths.lowerBound), AppModel.miniWidths.upperBound)
                        }
                        .onEnded { _ in
                            if let width = model.miniResize.draft { model.miniWidth = width }
                            model.miniResize.draft = nil
                            widthAtGrab = nil
                        })
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .help("Drag to resize")
        }
        .foregroundStyle(.white)
        .onHover { inside in withAnimation(Theme.hover) { hover = inside } }
    }

    private func button(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .bold))
                .frame(width: 40, height: 40).background(Color.white.opacity(0.16), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// The native controls drawn over the video.
struct PlayerChrome: View {
    @ObservedObject var controller: WebController
    let fallbackTitle: String
    @EnvironmentObject var model: AppModel
    @State private var scrub: Double?

    private var state: PlayerState { controller.state }
    private var visible: Bool { controller.chromeVisible || state.paused || controller.showTracks || controller.showSpeed }
    private var showSkip: Bool { !state.skipLabel.isEmpty && !state.blocked }

    var body: some View {
        ZStack {
            // Click to play/pause, double-click for full screen. Stands aside when Netflix
            // needs a click of its own ("are you still watching?").
            if !state.blocked {
                ClickCatcher { clicks in
                    // A click acts on release; a double-click undoes it and goes full screen.
                    controller.togglePlay()
                    if clicks == 2 { controller.toggleFullScreen() }
                }
            }

            if state.busy && !state.blocked {
                Spinner(size: 40)
                    .padding(22).background(Color.black.opacity(0.35), in: Circle())
                    .allowsHitTesting(false)
            } else if state.paused && !state.blocked {
                Image(systemName: "play.fill").font(.system(size: 34, weight: .bold))
                    .frame(width: 92, height: 92).background(Color.black.opacity(0.45), in: Circle())
                    .allowsHitTesting(false)
            }

            VStack(spacing: 0) {
                if visible { topBar.transition(.opacity) }
                Spacer()
                if showSkip {
                    HStack {
                        Spacer()
                        Button(state.skipLabel) { controller.cmd("click", "[data-uia^=\"player-skip-\"]") }
                            .buttonStyle(PillButtonStyle(prominent: true))
                            .padding(.trailing, 34).padding(.bottom, 14)
                    }
                    .transition(.opacity)
                }
                if visible && !state.blocked { bottomBar.transition(.opacity) }
            }
            // It comes and goes with Netflix's own (hidden) button, so it fades rather than pops.
            .animation(Theme.fade, value: showSkip)
        }
        .foregroundStyle(.white)
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button { model.closeWeb() } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold))
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back (Esc)")
            titleLine
                .font(.system(size: 16)).lineLimit(1)
                .shadow(color: .black.opacity(0.8), radius: 4)
            Spacer()
            Button { model.setMini(true) } label: {
                Image(systemName: "pip.enter").font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Mini player")
        }
        .padding(.leading, 84).padding(.trailing, 24)
        .frame(height: 62)
        .background(LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom)
            .frame(height: 120).allowsHitTesting(false), alignment: .top)
    }

    /// "Show   S1 E5   Episode title" for episodes, just the title for movies.
    private var titleLine: Text {
        let name = state.title.isEmpty ? fallbackTitle : state.title
        guard let info = controller.nowPlaying, let e = info.episode else {
            return Text(controller.nowPlaying?.title ?? name).fontWeight(.semibold)
        }
        let number = info.season.map { "S\($0) E\(e)" } ?? "E\(e)"
        return Text(name).fontWeight(.bold)
            + Text("   \(number)   ").fontWeight(.semibold).foregroundColor(.white.opacity(0.65))
            + Text(info.title)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Text("+ " + clock(scrub.map { $0 * state.duration } ?? state.time)).monospacedDigit()
                Scrubber(fraction: state.duration > 0 ? state.time / state.duration : 0, scrub: $scrub) { f in
                    controller.seek(toMilliseconds: f * state.duration)
                } onScrubbing: { controller.scrubbing = $0; controller.showChrome() }
                Text("- " + clock(state.duration - (scrub.map { $0 * state.duration } ?? state.time))).monospacedDigit()
            }
            .font(.system(size: 12, weight: .medium))

            HStack(spacing: 6) {
                icon(state.paused ? "play.fill" : "pause.fill", size: 22, help: "Play/Pause (Space)") { controller.togglePlay() }
                icon("gobackward.10", help: "Back 10 seconds (←)") { controller.seek(toMilliseconds: state.time - 10_000) }
                icon("goforward.10", help: "Forward 10 seconds (→)") { controller.seek(toMilliseconds: state.time + 10_000) }
                icon(state.muted || state.volume == 0 ? "speaker.slash.fill" : state.volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill",
                     help: "Mute (M)") { controller.toggleMute() }
                Slider(value: Binding(get: { state.muted ? 0 : state.volume }, set: { controller.setVolume($0) }), in: 0...1)
                    .controlSize(.small).tint(.white).frame(width: 90)
                Spacer()
                if state.hasNext {
                    icon("forward.end.fill", help: "Next episode") { controller.cmd("next") }
                }
                icon("captions.bubble.fill", help: "Audio & subtitles") { controller.showTracks.toggle() }
                    .popover(isPresented: $controller.showTracks, arrowEdge: .top) { TracksPanel(controller: controller) }
                icon("gauge.with.needle.fill", help: "Playback speed") { controller.showSpeed.toggle() }
                    .popover(isPresented: $controller.showSpeed, arrowEdge: .top) { SpeedPanel(controller: controller) }
                icon("arrow.up.left.and.arrow.down.right", help: "Full screen (F)") { controller.toggleFullScreen() }
            }
        }
        .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 18)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
    }

    private func icon(_ name: String, size: CGFloat = 17, help: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            controller.showChrome()
        } label: {
            Image(systemName: name).font(.system(size: size, weight: .semibold))
                .frame(width: 42, height: 38).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Reports clicks on the video with the click count. A press that moves the window or the
/// pointer is a drag, not a click, so it reports nothing.
struct ClickCatcher: NSViewRepresentable {
    let onClick: (Int) -> Void

    final class Catcher: NSView {
        var onClick: ((Int) -> Void)?
        private var pressed: (pointer: NSPoint, window: NSPoint)?

        override func mouseDown(with event: NSEvent) {
            // The top strip is the window's title bar: a press there moves the window. Full
            // screen has no title bar, so there the whole picture takes clicks.
            if let window, !window.styleMask.contains(.fullScreen), event.locationInWindow.y > window.frame.height - 62 {
                window.performDrag(with: event)
                return
            }
            pressed = (NSEvent.mouseLocation, window?.frame.origin ?? .zero)
        }

        override func mouseUp(with event: NSEvent) {
            guard let pressed else { return }
            self.pressed = nil
            let pointer = NSEvent.mouseLocation
            guard window?.frame.origin == pressed.window,
                  hypot(pointer.x - pressed.pointer.x, pointer.y - pressed.pointer.y) < 4 else { return }
            onClick?(event.clickCount)
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.onClick = onClick }
}

struct Scrubber: View {
    let fraction: Double
    @Binding var scrub: Double?
    let onSeek: (Double) -> Void
    let onScrubbing: (Bool) -> Void
    @State private var hover = false

    var body: some View {
        GeometryReader { geo in
            let shown = min(1, max(0, scrub ?? fraction))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.28)).frame(height: hover || scrub != nil ? 6 : 4)
                Capsule().fill(Theme.accent).frame(width: geo.size.width * shown, height: hover || scrub != nil ? 6 : 4)
                Circle().fill(Theme.accent).frame(width: 14, height: 14)
                    .offset(x: geo.size.width * shown - 7)
                    .opacity(hover || scrub != nil ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if scrub == nil { onScrubbing(true) }
                    scrub = min(1, max(0, g.location.x / max(geo.size.width, 1)))
                }
                .onEnded { g in
                    onSeek(min(1, max(0, g.location.x / max(geo.size.width, 1))))
                    scrub = nil
                    onScrubbing(false)
                })
            .onHover { h in withAnimation(Theme.hover) { hover = h } }
        }
        .frame(height: 20)
    }
}

struct TracksPanel: View {
    @ObservedObject var controller: WebController

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            column("Audio", controller.state.audio) { controller.cmd("audio", $0) }
            Divider()
            column("Subtitles", controller.state.text) { controller.cmd("text", $0) }
        }
        .padding(16)
        .frame(maxHeight: 360)
    }

    private func column(_ title: String, _ tracks: [PlayerTrack], _ pick: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary).padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(tracks) { t in CheckRow(name: t.name, on: t.on) { pick(t.id) } }
                }
                .softScrollbar()
            }
        }
        .frame(width: 190, alignment: .leading)
    }
}

/// The playback speed menu.
struct SpeedPanel: View {
    @ObservedObject var controller: WebController

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Speed").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary).padding(.bottom, 4)
            ForEach([0.5, 0.75, 1.0, 1.25, 1.5], id: \.self) { r in
                CheckRow(name: r == 1 ? "Normal" : String(format: "%gx", r), on: abs(controller.state.rate - r) < 0.01) { controller.cmd("rate", r) }
            }
        }
        .padding(16)
        .frame(width: 140, alignment: .leading)
    }
}

/// One choice in a player menu, ticked when it is the current one.
struct CheckRow: View {
    let name: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).opacity(on ? 1 : 0)
                Text(name).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5).padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
