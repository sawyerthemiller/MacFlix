import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    private var showsBridge: Bool { model.showsBridge }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            // The Netflix page behind every API call. Visible only while signing in. The rest
            // of the time it is shrunk to a single point in the corner: a web view keeps
            // tracking the mouse even when invisible, and at full size its links fought the
            // app over the cursor (hand vs arrow) wherever they sat under the pointer.
            WebViewHost(webView: model.bridge.webView)
                .frame(maxWidth: showsBridge ? .infinity : 1, maxHeight: showsBridge ? .infinity : 1)
                .padding(.top, showsBridge ? Theme.header : 0)
                .opacity(showsBridge ? 1 : 0)
                .allowsHitTesting(showsBridge)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .ignoresSafeArea()

            switch model.phase {
            case .launching: SplashView()
            case .signedOut where !showsBridge: SplashView()
            case .signedOut:
                SignInHeader()
            case .profiles: ProfilesView()
            case .browsing: BrowseView().ignoresSafeArea()
            case .failed:
                VStack(spacing: 22) {
                    Wordmark(size: 72)
                    Button { Task { await model.start() } } label: { Label("Try Again", systemImage: "arrow.clockwise") }
                        .buttonStyle(PillButtonStyle(prominent: true))
                }
            }

            if let state = model.detail, model.phase == .browsing {
                Theme.scrim.ignoresSafeArea().onTapGesture { model.detail = nil }
                    .transition(.opacity).zIndex(1)
                DetailView(state: state)
                    .frame(maxWidth: 880)
                    .padding(.top, 44).padding(.bottom, 28).padding(.horizontal, 30)
                    .transition(.card).zIndex(2)
            }

            if let target = model.web {
                // Full window, or a small card in the corner while the mini player is on.
                let mini = model.mini && target.isWatch
                WebOverlay(target: target, captions: model.captions, autoplay: model.autoplayNext).id(target.id)
                    .frame(width: mini ? model.miniWidth : nil, height: mini ? model.miniWidth * 9 / 16 : nil)
                    // Covers the resize when switching between full and mini. The player itself is
                    // never faded out: at zero opacity WebKit can stop drawing it, and it sometimes
                    // didn't come back until something else on screen changed.
                    .overlay { Color.black.opacity(model.miniSwapping ? 1 : 0).allowsHitTesting(false) }
                    .clipShape(RoundedRectangle(cornerRadius: mini ? 12 : 0, style: .continuous))
                    .shadow(color: .black.opacity(mini ? 0.6 : 0), radius: 24, y: 10)
                    .padding(mini ? 24 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .ignoresSafeArea()
                    .transition(.opacity).zIndex(3)
                if mini { MiniOutline(resize: model.miniResize).zIndex(3) }
            }

            if let limit = model.streamLimit {
                Theme.scrim.ignoresSafeArea().onTapGesture { model.streamLimit = nil }
                    .transition(.opacity).zIndex(4)
                NoticeCard(icon: Symbol.tooManyPeople, title: "Too many people are using this account",
                           subtitle: limit.video?.title ?? "",
                           message: "Your Netflix plan's screen limit has been reached. Stop playback on another device, or wait a moment, then try again.",
                           code: limit.code) {
                    Button { model.retryPlayback() } label: { Label("Try Again", systemImage: "arrow.clockwise") }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .keyboardShortcut(.defaultAction)
                    Button("Manage Devices") { model.openAccount() }.buttonStyle(PillButtonStyle())
                    Button("Close") { model.streamLimit = nil }.buttonStyle(PillButtonStyle())
                        .keyboardShortcut(.cancelAction)
                }
                .transition(.card).zIndex(4)
            }

            if model.showSettings {
                // An explicit place in the stack: without it a view that is leaving drops to the
                // back and its exit animation happens out of sight.
                Theme.scrim.ignoresSafeArea().onTapGesture { model.showSettings = false }
                    .transition(.opacity).zIndex(5)
                SettingsCard().transition(.card).zIndex(6)
            }

            if let toast = model.toast {
                VStack {
                    Spacer()
                    Text(toast).font(Theme.font(13, .semibold))
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.15)))
                        .padding(.bottom, 28)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
                .zIndex(10)   // a view being removed drops to the back without this, and its exit never shows
            }
        }
        .animation(Theme.appear, value: model.detail?.video.id)
        .animation(Theme.appear, value: model.web)
        .animation(Theme.appear, value: model.showSettings)
        .animation(Theme.appear, value: model.streamLimit)
        .foregroundStyle(.white)
        .font(Theme.font(13))
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .task { await model.start() }
    }
}

/// While the mini player's corner is dragged, an outline shows the size it will take.
struct MiniOutline: View {
    @ObservedObject var resize: MiniResize

    var body: some View {
        if let draft = resize.draft {
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.85), lineWidth: 2)
                .frame(width: draft, height: draft * 9 / 16)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }
}

/// The card for problems that are the account's, not Netflix changing something.
struct NoticeCard<Actions: View>: View {
    let icon: String
    let title: String
    var subtitle = ""
    let message: String
    var code = ""
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 76, height: 76)
                .background(Theme.accent.opacity(0.14), in: Circle())
            Text(title).font(Theme.font(22, .bold)).multilineTextAlignment(.center)
            if !subtitle.isEmpty {
                Text(subtitle).font(Theme.font(13, .semibold)).foregroundStyle(Theme.dim)
            }
            Text(message).font(Theme.font(14)).lineSpacing(3)
                .foregroundStyle(Color.white.opacity(0.85)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) { actions }.padding(.top, 6)
            if !code.isEmpty {
                Text("Netflix error \(code)").font(Theme.font(11)).foregroundStyle(Theme.dim)
            }
        }
        .padding(34)
        .frame(width: 470)
        .panel()
    }
}

struct SettingsCard: View {
    @EnvironmentObject var model: AppModel
    /// Bytes of saved pictures on disk; nil until it has been measured.
    @State private var cacheSize: Int?
    @State private var measured = SettingsHeights.Value()

    private static let padding: CGFloat = 30, titleHeight: CGFloat = 48, footerHeight: CGFloat = 54
    /// Kept clear above and below the card, for the window's edges and its buttons.
    private static let margin: CGFloat = 44
    private static let sectionGap: CGFloat = 26

    var body: some View {
        GeometryReader { window in
            card(room: window.size.height - (Self.margin + Self.padding) * 2 - Self.titleHeight - Self.footerHeight)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { cacheSize = await ImageStore.diskSize() }
    }

    /// `room` is the most height the settings themselves can have.
    private func card(room: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(Theme.font(22, .bold)).frame(height: Self.titleHeight, alignment: .top)
            // Scrolls only when the window is too short to show it all; title and Done stay put.
            if measured.total <= room {
                sections
            } else {
                // Ends just after the last setting that fits whole, so none is cut through.
                ScrollView(showsIndicators: false) { sections.noSideways() }
                    .frame(height: measured.ends.map { $0 + 8 }.filter { $0 <= room }.max() ?? room)
                    // Sections scrolling out are cut along a curve, like the Custom Hiding list.
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            HStack {
                Spacer()
                Button("Done") { model.showSettings = false }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .keyboardShortcut(.cancelAction)
            }
            .frame(height: Self.footerHeight, alignment: .bottom)
        }
        .padding(Self.padding)
        .frame(width: 620)
        .panel()
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 0) {
            section("General") {
                row("Blur unwatched episodes", "Blurs the picture of episodes you haven't started, to avoid spoilers.") {
                    PillSwitch(isOn: $model.blurUnwatched)
                }
                row("Animated bokeh background", "Soft red lights drifting slowly behind the rows of titles.") {
                    PillSwitch(isOn: $model.bokeh)
                }
                row("Picture cache", "\(cacheSize.map { ImageStore.sizeLabel($0) + " of posters" } ?? "Posters") and banners kept on this Mac so they load straight away. Clearing it restarts MacFlix.") {
                    Button("Clear") {
                        ImageStore.clear()
                        AppDelegate.restart()
                    }
                    .buttonStyle(PillButtonStyle())
                }
            }
            section("Hiding") {
                row("Hero section", "The large banner at the top of Home, TV Shows and Movies.") {
                    PillSwitch(isOn: $model.hideHero)
                }
                row("Banner images", "The large picture behind a title's name on its info card and in the hero section.") {
                    PillSwitch(isOn: $model.hideBanners)
                }
                row("Live events row", "The live and upcoming events row, such as WWE.") {
                    PillSwitch(isOn: $model.hideLiveRow)
                }
                row("Watch progress", "The red progress bar on title cards and episodes.") {
                    PillSwitch(isOn: $model.hideProgress)
                }
            }
            section("Custom Hiding") {
                HStack(alignment: .top, spacing: 16) {
                    Text("Rows with these titles are hidden. The bin next to a row's title adds it here.")
                        .font(Theme.font(12)).foregroundStyle(Theme.dim)
                    Spacer()
                    Button { withAnimation(Theme.shift) { model.hiddenRows.append(HiddenRow(title: "")) } } label: {
                        Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                            .frame(width: 24, height: 24).background(Color.white.opacity(0.12), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                if !model.hiddenRows.isEmpty {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 6) {
                            ForEach($model.hiddenRows) { $entry in
                                EntryField(text: $entry.title) {
                                    let id = entry.id
                                    withAnimation(Theme.shift) { model.hiddenRows.removeAll { $0.id == id } }
                                }
                            }
                        }
                        .noSideways()
                    }
                    .frame(height: min(CGFloat(model.hiddenRows.count) * 36 - 6, 174))
                    .scrollbarNeverShown()
                    // Entries scrolling out are cut along the same curve as their own corners.
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            section("Player") {
                row("Captions", "How subtitles are cased in the player.") {
                    PillPicker(items: CaptionMode.allCases, selected: model.captions, title: \.title) { model.captions = $0 }
                }
                row("Autoplay next episode", "Starts the next episode by itself when one ends. When off, the player stops at the end.") {
                    PillSwitch(isOn: $model.autoplayNext)
                }
            }
        }
        .background(GeometryReader { geo in
            Color.clear.preference(key: SettingsHeights.self, value: .init(total: geo.size.height))
        })
        .coordinateSpace(name: "settings")
        .onPreferenceChange(SettingsHeights.self) { new in
            // The first measurement sizes the card as it opens; later ones are sections folding.
            if measured.total == 0 { measured = new } else { withAnimation(Theme.shift) { measured = new } }
        }
    }

    /// Marks where a setting ends, a place the scroll area may stop.
    private var end: some View {
        GeometryReader { geo in
            Color.clear.preference(key: SettingsHeights.self, value: .init(ends: [geo.frame(in: .named("settings")).maxY]))
        }
    }

    /// A titled group that folds away when its heading is clicked; folded ones are remembered.
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        let key = "settings:" + title, collapsed = model.collapsed.contains(key)
        return VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Theme.shift) { model.toggleCollapsed(key) } } label: {
                SectionHeading(title: title, collapsed: collapsed).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !collapsed {
                VStack(alignment: .leading, spacing: 18) { content() }.padding(.top, 14).transition(.opacity)
            }
        }
        .background(end)
        .padding(.bottom, Self.sectionGap)
    }

    private func row<Control: View>(_ title: String, _ detail: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.font(15, .semibold))
                Text(detail).font(Theme.font(12)).foregroundStyle(Theme.dim)
            }
            Spacer()
            control()
        }
        .background(end)
    }
}

/// How tall the settings are in full, and where each one ends.
private struct SettingsHeights: PreferenceKey {
    struct Value: Equatable {
        var total: CGFloat = 0
        var ends: [CGFloat] = []
    }
    static let defaultValue = Value()
    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        value.total = max(value.total, next.total)
        value.ends += next.ends
    }
}

struct SplashView: View {
    var body: some View {
        VStack(spacing: 22) {
            Wordmark(size: 72)
            Spinner()
        }
    }
}

struct SignInHeader: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Wordmark().padding(.leading, 84)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign in to Netflix").font(Theme.font(14, .bold))
                    Text("We never see or store your password")
                        .font(Theme.font(12)).foregroundStyle(Theme.dim)
                }
                Spacer()
                Button("Reload") { Task { await model.bridge.load("/login") } }.buttonStyle(PillButtonStyle())
            }
            .padding(.trailing, 20)
            .frame(height: Theme.header)
            .background(Color.black)   // the top of Netflix's flipped background picture is pure black
            Spacer()
        }
        .ignoresSafeArea()
    }
}

struct ProfilesView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 34) {
            Text("Select Profile").font(Theme.font(34, .bold))
            HStack(spacing: 26) {
                ForEach(model.profiles) { ProfileTile(profile: $0) }
            }
            RadioTick(title: "Always choose this profile automatically", isOn: $model.rememberProfile)
            Spinner().opacity(model.switchingProfile ? 1 : 0)
        }
        .padding(40)
    }
}

struct ProfileTile: View {
    let profile: Profile
    @EnvironmentObject var model: AppModel
    @State private var hover = false

    var body: some View {
        Button { Task { await model.select(profile) } } label: {
            VStack(spacing: 12) {
                ProfileAvatar(profile: profile, size: 132)
                    .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous).strokeBorder(Color.white.opacity(hover ? 1 : 0), lineWidth: 3))
                Text(profile.name).font(Theme.font(16)).foregroundStyle(hover ? Color.white : Theme.dim)
            }
            .scaleEffect(hover ? 1.04 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Theme.hover) { hover = h } }
        .disabled(model.switchingProfile)
    }
}
