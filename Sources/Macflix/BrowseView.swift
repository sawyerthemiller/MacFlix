import SwiftUI

struct BrowseView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack(alignment: .top) {
            // Taken away while the player or a page covers the window, so it costs nothing there.
            if model.bokeh, model.web == nil || model.mini { BokehBackground().transition(.opacity) }
            ScrollView {
                // Each tab is its own page, so switching fades one out as the next fades in. The
                // stack lets the two overlap while they cross, instead of sitting one under the other.
                ZStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 0) { content }
                        .softScrollbar()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 60)
                        .id(model.tab)
                        .transition(.opacity)
                }
            }
            .coordinateSpace(name: "browse")
            .animation(Theme.shift, value: model.tab)
            // Clicking anywhere outside the search field takes the cursor out of it.
            .simultaneousGesture(TapGesture().onEnded { NSApp.keyWindow?.makeFirstResponder(nil) })
            NavBar()
        }
        .animation(Theme.fade, value: model.bokeh)
    }

    @ViewBuilder private var content: some View {
        if !model.query.trimmingCharacters(in: .whitespaces).isEmpty {
            searchContent
        } else if model.tab == .myList {
            myListContent
        } else {
            rowsContent(model.tab)
        }
    }

    @ViewBuilder private var searchContent: some View {
        Color.clear.frame(height: Theme.header + 32)
        if let results = model.searchResults, !model.searching {
            if results.isEmpty {
                EmptyState(icon: "magnifyingglass", title: "Nothing found for “\(model.query)”")
            } else {
                VideoGrid(videos: results)
            }
        } else {
            Spinner(size: 40).frame(maxWidth: .infinity).padding(.top, 140)
        }
    }

    @ViewBuilder private var myListContent: some View {
        Color.clear.frame(height: Theme.header + 32)
        if let list = model.myList {
            if list.isEmpty {
                EmptyState(icon: "plus.circle", title: "Your list is empty", message: "Add shows and movies with the + button and they'll show up here.")
            } else {
                VideoGrid(videos: list)
            }
        } else if model.failedTabs.contains(.myList) {
            failure(.myList)
        } else {
            Spinner(size: 40).frame(maxWidth: .infinity).padding(.top, 140)
        }
    }

    @ViewBuilder private func rowsContent(_ tab: AppModel.Tab) -> some View {
        if let rows = model.rows[tab] {
            if let hero = model.hero[tab], !model.hideHero {
                HeroView(video: hero).padding(.bottom, -70)
            } else {
                Color.clear.frame(height: Theme.header + 32)
            }
            // Not lazy: every row has an exact height and builds its own cards only near the
            // screen (see RowView), so the page never has to guess its height.
            VStack(alignment: .leading, spacing: 0) {
                // A row that loaded empty is left out entirely.
                ForEach(rows.filter { model.shows($0) && $0.videos?.isEmpty != true }) { RowView(tab: tab, row: $0) }
            }
        } else if model.failedTabs.contains(tab) {
            Color.clear.frame(height: Theme.header + 32)
            failure(tab)
        } else {
            Spinner(size: 40).frame(maxWidth: .infinity).padding(.top, 260)
        }
    }

    private func failure(_ tab: AppModel.Tab) -> some View {
        VStack(spacing: 14) {
            EmptyState(icon: "exclamationmark.triangle", title: "Couldn't load \(tab.rawValue)")
            Button("Try Again") { model.reload(tab) }.buttonStyle(PillButtonStyle(prominent: true))
        }
        .frame(maxWidth: .infinity)
    }
}

/// The header: the page's name after the wordmark, the sections pill in the middle (moving over
/// for the Genres pill on pages that have genres), and the search and profile pill on the right,
/// which stretches across to the wordmark to become the search bar.
struct NavBar: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var searchFocused: Bool
    @State private var searchOpen = false
    /// The dropdown that's open, if any; only ever one at a time.
    @State private var menu: Dropdown?

    private enum Dropdown { case genres, profile }

    /// Where the wordmark starts, clear of the window buttons.
    private static let start: CGFloat = 84
    private static let trailing: CGFloat = 24
    private static let gap: CGFloat = 20
    private static let searchItem: CGFloat = 55, profileItem: CGFloat = 50
    /// Width of the right pill at rest.
    private static let sidePill = searchItem + profileItem + (NavPill.margin + NavPill.overhang) * 2

    private var genres: [Genre] { model.subgenres[model.tab] ?? [] }

    /// What the Genres pill says on a page, or nil on pages without one.
    private func genreLabel(_ tab: AppModel.Tab) -> String? {
        model.subgenres[tab]?.isEmpty == false ? model.genre[tab]?.name ?? "Genres" : nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            if menu != nil {
                // Clicking anywhere else, or Esc, puts the dropdown away.
                Color.clear.contentShape(Rectangle()).onTapGesture { menu = nil }
                    .background { Button("") { menu = nil }.keyboardShortcut(.cancelAction).opacity(0) }
            }
            bar
        }
        .animation(Theme.appear, value: menu)
        .onChanged(of: model.focusSearch) { _, _ in openSearch() }
        .onChanged(of: model.tab) { _, _ in menu = nil }
    }

    private var bar: some View {
        // The two sides share the width evenly, which centres the pills in the window; when it's
        // too narrow for that, the left side keeps the room it needs and the pills move over.
        HStack(spacing: 16) {
            HStack(spacing: Self.gap) {
                Wordmark()
                ZStack(alignment: .leading) {
                    Text(model.tab.rawValue).font(Theme.font(16, .medium)).fixedSize()
                        .id(model.tab).transition(.opacity)
                }
                .animation(Theme.shift, value: model.tab)
                .opacity(searchOpen ? 0 : 1)
            }
            .padding(.leading, Self.start)
            .frame(maxWidth: .infinity, alignment: .leading)
            pills
                .opacity(searchOpen ? 0 : 1)
                .allowsHitTesting(!searchOpen)
            Color.clear.frame(width: Self.sidePill, height: 1)
                .padding(.trailing, Self.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: Theme.header)
        .overlay(alignment: .trailing) {
            sidePill
                .padding(.leading, Self.start + Wordmark().width + Self.gap)
                .padding(.trailing, Self.trailing)
        }
        .animation(Theme.glide, value: searchOpen)
        .background(alignment: .top) { ProgressiveBlur().frame(height: Theme.header * 2) }
    }

    private var pills: some View {
        HStack(spacing: 16) {
            // The Genres pill coming, going or changing width is what moves this one over.
            TabPill(selection: $model.tab) { genreLabel($0) != genreLabel($1) }
            if !genres.isEmpty {
                genrePill.transition(.scale(scale: 0.5, anchor: .leading).combined(with: .opacity))
            }
        }
        .fixedSize()
        .animation(Theme.glide, value: genres.isEmpty)
        .animation(Theme.glide, value: model.genre[model.tab])
    }

    private var genrePill: some View {
        Button { menu = menu == .genres ? nil : .genres } label: {
            HStack(spacing: 8) {
                Text(genreLabel(model.tab) ?? "Genres").font(Theme.font(14, .semibold))
                    .lineLimit(1).frame(maxWidth: 130)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.dim)
                    .rotationEffect(.degrees(menu == .genres ? 180 : 0))
            }
            .padding(.horizontal, 10)
            .navPill()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) {
            if menu == .genres { dropdown(from: .top, genreList) }
        }
    }

    private var genreList: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 2) {
                genreRow("All \(model.tab.rawValue)", nil)
                ForEach(genres) { genreRow($0.name, $0) }
            }
        }
        // As tall as its rows, up to what fits under the header in the smallest window.
        .frame(width: 240, height: min(CGFloat(genres.count + 1) * 32, 440))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func genreRow(_ title: String, _ genre: Genre?) -> some View {
        MenuRow(title: title, icon: model.genre[model.tab] == genre ? "checkmark" : nil) {
            menu = nil
            if model.genre[model.tab] != genre { model.setGenre(genre, for: model.tab) }
        }
    }

    /// At rest a magnifying glass and the profile picture. The text box is always there (at no
    /// width while closed), so it can take the cursor the moment the pill opens.
    private var sidePill: some View {
        HStack(spacing: 0) {
            Button { openSearch() } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(searchOpen ? Theme.dim : Color.white)
                    .frame(width: Self.searchItem, height: NavPill.itemHeight).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(searchOpen ? "" : "Search")
            TextField("Titles, people, genres", text: $model.query)
                .textFieldStyle(.plain)
                .font(Theme.font(16))
                .focused($searchFocused)
                .onExitCommand { closeSearch() }
                .frame(minWidth: 0, maxWidth: searchOpen ? .infinity : 0)
                .opacity(searchOpen ? 1 : 0)
                .allowsHitTesting(searchOpen)
            if searchOpen {
                Button { closeSearch() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(Theme.dim)
                        .frame(width: 40, height: NavPill.itemHeight).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close search")
                .transition(.opacity)
            }
            Button { menu = menu == .profile ? nil : .profile } label: {
                ProfileAvatar(profile: model.profile, size: 34)
                    .frame(width: Self.profileItem, height: NavPill.itemHeight).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .navPill()
        .overlay(alignment: .topTrailing) {
            if menu == .profile { dropdown(from: .topTrailing, profileMenu) }
        }
        .onChanged(of: searchFocused) { _, focused in
            if focused { searchOpen = true } else if model.query.isEmpty { searchOpen = false }
        }
        .onChanged(of: model.query) { _, query in
            if !query.isEmpty { searchOpen = true } else if !searchFocused { searchOpen = false }
        }
    }

    private func openSearch() {
        menu = nil
        searchOpen = true
        searchFocused = true
    }

    private func closeSearch() {
        model.query = ""
        searchFocused = false
        searchOpen = false
    }

    private var profileMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let p = model.profile {
                HStack(spacing: 10) {
                    ProfileAvatar(profile: p, size: 34)
                    Text(p.name).font(Theme.font(14, .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 8)
                Divider().padding(.bottom, 4)
            }
            profileRow("Account Settings", "gearshape") { model.openAccount() }
            profileRow("Switch Profile…", "person.2") { model.switchProfiles() }
            profileRow("Settings", "slider.horizontal.3") { model.showSettings = true }
            Divider().padding(.vertical, 4)
            profileRow("Sign Out", "rectangle.portrait.and.arrow.right") { model.signOut() }
        }
        .frame(width: 210)
    }

    private func profileRow(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        MenuRow(title: title, icon: icon) {
            menu = nil
            action()
        }
    }

    /// The frosted panel that opens under a pill, growing out of the pill's `corner`.
    private func dropdown<Content: View>(from corner: UnitPoint, _ content: Content) -> some View {
        content
            .padding(10)
            .frostedGlass(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
            .offset(y: NavPill.height + 8)
            .transition(.scale(scale: 0.95, anchor: corner).combined(with: .opacity))
    }
}

/// Blur that is strongest at the top edge and thins out to nothing at the bottom. Three
/// blur layers of rising strength, each faded out sooner than the last, stack up to a
/// smooth ramp; a red-to-black tint over it keeps the header text readable over bright artwork.
struct ProgressiveBlur: View {
    var body: some View {
        ZStack {
            layer(.ultraThinMaterial, until: 1)
            layer(.thinMaterial, until: 0.62)
            layer(.regularMaterial, until: 0.32)
            // Netflix red in the top left running to black in the bottom right, thinning out downward with the blur.
            LinearGradient(colors: [Theme.accent.opacity(0.55), Color.black.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
        }
        .allowsHitTesting(false)
    }

    private func layer(_ material: Material, until end: CGFloat) -> some View {
        Rectangle().fill(material)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .clear, location: end)],
                                 startPoint: .top, endPoint: .bottom))
    }
}

struct MenuRow: View {
    let title: String
    let icon: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if let icon { Image(systemName: icon) } else { Color.clear }
                }
                .frame(width: 18, height: 16)
                Text(title).lineLimit(1)
                Spacer()
            }
            .font(Theme.font(13))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.white.opacity(hover ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct ProfileAvatar: View {
    let profile: Profile?
    var size: CGFloat

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.22, green: 0.42, blue: 0.9), Color(red: 0.55, green: 0.2, blue: 0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(String((profile?.name ?? "?").prefix(1)).uppercased())
                .font(Theme.font(size * 0.45, .bold))
            if let url = profile?.avatar { RemoteImage(url: url) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.16, style: .continuous))
    }
}

struct HeroView: View {
    let video: Video
    @EnvironmentObject var model: AppModel

    var body: some View {
        let art = model.artFor(video)
        StretchyHeader(height: model.hideBanners ? 470 : 620, space: "browse") { stretch in
        ZStack(alignment: .bottomLeading) {
            Color.clear
            if !model.hideBanners {
                // Faded with a mask, not an overlay, so no line of picture shows at the bottom edge
                // and whatever is behind the page (the bokeh lights) comes through.
                ZStack {
                    RemoteImage(url: art.backdrop ?? art.boxart, alignment: .top, maxPixel: 2880)
                        .scaleEffect(stretch, anchor: .top)   // before the mask, so the fade stays at the bottom edge
                    LinearGradient(colors: [Theme.bg.opacity(0.9), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5))
                }
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.3), .init(color: .black.opacity(0.3), location: 0.78), .init(color: .clear, location: 0.97)],
                                     startPoint: .top, endPoint: .bottom))
            }
            VStack(alignment: .leading, spacing: 14) {
                if let logo = art.logo {
                    RemoteImage(url: logo, contentMode: .fit, alignment: .bottomLeading, maxPixel: 900).frame(width: 380, height: 130)
                } else {
                    Text(video.title).font(Theme.font(46, .heavy)).lineLimit(2).shadow(radius: 8)
                }
                MetaLine(video: video)
                if !video.synopsis.isEmpty {
                    Text(video.synopsis).font(Theme.font(15)).lineLimit(3).lineSpacing(3)
                        .foregroundStyle(Color.white.opacity(0.92)).shadow(color: .black.opacity(0.7), radius: 4)
                }
                HStack(spacing: 10) {
                    Button { model.play(video) } label: {
                        Label(model.heroResumable(video) ? "Resume" : "Play", systemImage: "play.fill")
                    }
                        .buttonStyle(PillButtonStyle(prominent: true))
                    Button { model.openDetail(video) } label: { Label("More Info", systemImage: "info.circle") }
                        .buttonStyle(PillButtonStyle())
                    CircleButton(icon: model.inList(video) ? "checkmark" : "plus", help: model.inList(video) ? "Remove from My List" : "Add to My List") {
                        model.toggleMyList(video)
                    }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.leading, Theme.gutter)
            .padding(.bottom, 120)
        }
        }
    }
}
