import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// How big the window is the first time the app is opened.
    static let firstSize = CGSize(width: 1360, height: 860)
    /// Set by `MontereyApp` when the window still has to be given that size.
    @MainActor static var needsSize = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSWindow.allowsAutomaticWindowTabbing = false
        ImageStore.trim()
        NSApp.activate(ignoringOtherApps: true)
        // The window buttons sit lower than macOS puts them, level with the app's own header
        // controls (Back buttons, the wordmark), and are painted red. AppKit moves them back on
        // layout and can swap in new ones, so both are redone on every window update (from the
        // very first, so they never show in the wrong place) and whenever the window changes.
        // Once they're right, each pass is a quick check that changes nothing.
        for name in [NSWindow.didUpdateNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated {
                    guard let window = note.object as? NSWindow else { return }
                    if Self.needsSize, window.isVisible, window.styleMask.contains(.resizable) {
                        Self.needsSize = false
                        window.setContentSize(Self.firstSize)
                        window.center()
                    }
                    Self.placeWindowButtons(window)
                    WindowLights.apply(to: window)
                }
            }
        }
    }

    /// Quits and opens the app again from the same place, which picks up a newer build that was
    /// put there while it was running. A small shell waits for this process to be gone first.
    static func restart() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; open \"$2\"", "restart",
                          String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        guard (try? task.run()) != nil else { return }
        NSApp.terminate(nil)
    }

    @MainActor private static func placeWindowButtons(_ window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton), let strip = close.superview?.superview else { return }
        let stripFrame = NSRect(x: 0, y: window.frame.height - Theme.header, width: window.frame.width, height: Theme.header)
        if strip.frame != stripFrame { strip.frame = stripFrame }
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(kind) else { continue }
            let y = (Theme.header - button.frame.height) / 2
            if button.frame.minY != y { button.setFrameOrigin(NSPoint(x: button.frame.minX, y: y)) }
        }
    }
}

@main
enum Launcher {
    static func main() {
        // AppKit-drawn pieces (menu highlights, text selection) ignore SwiftUI's tint, so the
        // app's own copy of the system accent setting is pinned to red before AppKit reads it.
        UserDefaults.standard.set(0, forKey: "AppleAccentColor")
        UserDefaults.standard.set("1.000000 0.733333 0.721569 Red", forKey: "AppleHighlightColor")
        if #available(macOS 13.0, *) { MacflixApp.main() } else { MontereyApp.main() }
    }
}

@available(macOS 13.0, *)
struct MacflixApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("MacFlix", id: "main") { MainWindow(model: model) }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(AppDelegate.firstSize)
            .commands { AppCommands(model: model) }
    }
}

/// The same app for macOS 12, which has no single-window scene. `AppCommands` takes away New
/// Window and the delegate turns off tabs, so there's still only ever one.
struct MontereyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    /// There's no `defaultSize` either. Checked before the window exists, since it saves its place
    /// as soon as it does; one that's been open before keeps the place it had. Only the app's own
    /// settings count: the Mac-wide ones hold window places too.
    init() {
        let own = Bundle.main.bundleIdentifier.flatMap(UserDefaults.standard.persistentDomain(forName:)) ?? [:]
        AppDelegate.needsSize = !own.keys.contains { $0.hasPrefix("NSWindow Frame") }
    }

    var body: some Scene {
        // Without an id, the window's place is saved under a name that changes every launch.
        WindowGroup("MacFlix", id: "main") { MainWindow(model: model) }
            .windowStyle(.hiddenTitleBar)
            .commands { AppCommands(model: model) }
    }
}

struct MainWindow: View {
    let model: AppModel

    var body: some View {
        RootView()
            .environmentObject(model)
            .frame(minWidth: 1040, minHeight: 660)
    }
}

private struct AppCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}
        CommandGroup(before: .appTermination) {
            Button("Restart MacFlix") { AppDelegate.restart() }
        }
        CommandGroup(after: .toolbar) {
            Button("Reload") { model.reload(model.tab) }
                .keyboardShortcut("r")
                .disabled(model.phase != .browsing)
            Button("Search") {
                model.web = nil
                model.detail = nil
                model.focusSearch += 1
            }
            .keyboardShortcut("f")
            .disabled(model.phase != .browsing)
            Button("Back") { model.closeWeb() }
                .keyboardShortcut("[")
                .disabled(model.web == nil)
        }
        CommandMenu("Account") {
            Button("Switch Profile…") { model.switchProfiles() }
                .disabled(model.phase != .browsing)
            Button("Account Settings") { model.openAccount() }
            Divider()
            Button("Sign Out") { model.signOut() }
        }
    }
}
