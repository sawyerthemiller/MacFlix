import SwiftUI

struct BrowseView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack(alignment: .top) {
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
        Color.clear.frame(height: 96)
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
        Color.clear.frame(height: 96)
        Text("My List").font(.system(size: 26, weight: .bold)).padding(.horizontal, Theme.gutter).padding(.bottom, 18)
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
                Color.clear.frame(height: 96)
            }
            // Not lazy: every row has an exact height and builds its own cards only near the
            // screen (see RowView), so the page never has to guess its height.
            VStack(alignment: .leading, spacing: 0) {
                // A row that loaded empty is left out entirely.
                ForEach(rows.filter { model.shows($0) && $0.videos?.isEmpty != true }) { RowView(tab: tab, row: $0) }
            }
        } else if model.failedTabs.contains(tab) {
            Color.clear.frame(height: 96)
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

struct NavBar: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var searchFocused: Bool
    @State private var searchOpen = false

    var body: some View {
        HStack(spacing: 22) {
            Wordmark().padding(.leading, 84)
            ForEach(AppModel.Tab.allCases) { tab in
                NavTab(title: tab.rawValue, on: model.tab == tab && model.query.isEmpty) {
                    model.query = ""
                    model.tab = tab
                }
            }
            if let genres = model.subgenres[model.tab], !genres.isEmpty, model.query.isEmpty {
                Menu {
                    Button("All \(model.tab.rawValue)") { model.setGenre(nil, for: model.tab) }
                    Divider()
                    ForEach(genres) { g in Button(g.name) { model.setGenre(g, for: model.tab) } }
                } label: {
                    Text(model.genre[model.tab]?.name ?? "Genres").font(.system(size: 13, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            Spacer()
            // A round magnifying glass that opens into the search pill when clicked, and closes
            // again once it is empty and the cursor has left it. The text box is always there
            // (at no width while closed), so it can take the cursor the moment the pill opens.
            HStack(spacing: 0) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim).frame(width: 30, height: 30)
                TextField("Titles, people, genres", text: $model.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .frame(width: searchOpen ? 190 : 0)
                    .opacity(searchOpen ? 1 : 0)
                    .allowsHitTesting(searchOpen)
                if searchOpen && !model.query.isEmpty {
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.dim) }
                        .buttonStyle(.plain)
                        .padding(.leading, 6)
                }
            }
            .font(.system(size: 13))
            .padding(.trailing, searchOpen ? 10 : 0)
            .background(Color.black.opacity(0.45), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(searchFocused ? 0.6 : 0.18)))
            .contentShape(Capsule())
            .onTapGesture { openSearch() }
            .help(searchOpen ? "" : "Search")
            .animation(Theme.pop, value: searchOpen)
            .onChange(of: searchFocused) { _, focused in
                if focused { searchOpen = true } else if model.query.isEmpty { searchOpen = false }
            }
            .onChange(of: model.query) { _, query in
                if !query.isEmpty { searchOpen = true } else if !searchFocused { searchOpen = false }
            }
            profileMenu
        }
        .padding(.trailing, 24)
        .frame(height: 64)
        .background(alignment: .top) { ProgressiveBlur().frame(height: 124) }
        .onChange(of: model.focusSearch) { _, _ in openSearch() }
    }

    private func openSearch() {
        searchOpen = true
        searchFocused = true
    }

    private var profileMenu: some View {
        Button { model.showAccountMenu.toggle() } label: {
            ProfileAvatar(profile: model.profile, size: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $model.showAccountMenu, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                if let p = model.profile {
                    HStack(spacing: 10) {
                        ProfileAvatar(profile: p, size: 34)
                        Text(p.name).font(.system(size: 14, weight: .semibold))
                    }
                    .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 8)
                    Divider().padding(.bottom, 4)
                }
                MenuRow(title: "Account Settings", icon: "gearshape") { model.openAccount() }
                MenuRow(title: "Switch Profile…", icon: "person.2") { model.switchProfiles() }
                MenuRow(title: "Settings", icon: "slider.horizontal.3") { model.showSettings = true }
                Divider().padding(.vertical, 4)
                MenuRow(title: "Sign Out", icon: "rectangle.portrait.and.arrow.right") { model.signOut() }
            }
            .padding(8)
            .frame(width: 220)
        }
    }
}

/// One of the header's section names. Under the pointer it brightens and gets a faint pill.
struct NavTab: View {
    let title: String
    let on: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            // Always takes the room of its bold form, so selecting a tab never shifts the others.
            Text(title).font(.system(size: 14, weight: .bold)).hidden()
                .overlay {
                    Text(title)
                        .font(.system(size: 14, weight: on ? .bold : .regular))
                        .foregroundStyle(on || hover ? Color.white : Theme.dim)
                        .fixedSize()
                }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Color.white.opacity(hover ? 0.1 : 0), in: Capsule())
                .contentShape(Capsule())
                // The pill is drawn outside the name's own space, so the header spacing is unchanged.
                .padding(.horizontal, -9).padding(.vertical, -5)
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(Theme.hover) { hover = inside } }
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
    let icon: String
    let action: () -> Void
    @EnvironmentObject var model: AppModel
    @State private var hover = false

    var body: some View {
        Button {
            model.showAccountMenu = false
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18)
                Text(title)
                Spacer()
            }
            .font(.system(size: 13))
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
                .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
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
            if model.hideBanners {
                Theme.bg
            } else {
                // Faded with a mask, not an overlay, so no line of picture shows at the bottom edge.
                Theme.bg
                RemoteImage(url: art.backdrop ?? art.boxart, alignment: .top, maxPixel: 2880)
                    .scaleEffect(stretch, anchor: .top)   // before the mask, so the fade stays at the bottom edge
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.3), .init(color: .black.opacity(0.3), location: 0.78), .init(color: .clear, location: 0.97)],
                                         startPoint: .top, endPoint: .bottom))
                LinearGradient(colors: [Theme.bg.opacity(0.9), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5))
            }
            VStack(alignment: .leading, spacing: 14) {
                if let logo = art.logo {
                    RemoteImage(url: logo, contentMode: .fit, alignment: .bottomLeading, maxPixel: 900).frame(width: 380, height: 130)
                } else {
                    Text(video.title).font(.system(size: 46, weight: .heavy)).lineLimit(2).shadow(radius: 8)
                }
                MetaLine(video: video)
                if !video.synopsis.isEmpty {
                    Text(video.synopsis).font(.system(size: 15)).lineLimit(3).lineSpacing(3)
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
