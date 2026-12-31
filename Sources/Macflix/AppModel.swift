import SwiftUI

/// What the web overlay is showing: the player, or Netflix's account page.
struct WebTarget: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let isWatch: Bool
    let title: String
}

/// How subtitles are cased in the player.
enum CaptionMode: String, CaseIterable, Identifiable {
    case lowercase, original, uppercase
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// CSS `text-transform` value.
    var css: String { self == .original ? "none" : rawValue }
}

/// One line in Custom Hiding. Its own id keeps an entry's text box tied to it while
/// entries above it come and go.
struct HiddenRow: Identifiable, Equatable {
    let id = UUID()
    var title: String
}

/// Shown on the notice card when Netflix says the account's screen limit is reached.
struct StreamLimit: Equatable {
    var code: String
    var video: Video?
}

struct DetailState: Equatable {
    var video: Video
    var seasons: [Season] = []
    var seasonsLoaded = false
    var season: Season?
    var episodes: [Video] = []
    var loadingEpisodes = false
    var similars: [Video] = []
    /// For a show: the episode it would resume at.
    var resume: Video?

    /// Whether Play picks up something already started.
    var resumable: Bool { Self.resumable(video, at: resume) }

    /// A movie resumes when it has progress; a show when the episode it would play is
    /// part-watched or past the first one.
    static func resumable(_ video: Video, at resume: Video?) -> Bool {
        guard video.isShow else { return video.progress != nil }
        guard let r = resume else { return false }
        return r.progress != nil || (r.season ?? 1, r.episode ?? 1) != (1, 1)
    }
}

@MainActor
final class MiniResize: ObservableObject {
    @Published var draft: CGFloat?
}

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable { case launching, signedOut, profiles, browsing, failed }
    enum Tab: String, CaseIterable, Identifiable {
        case home = "Watch Instantly", shows = "TV Shows", movies = "Movies", myList = "My List"
        var id: String { rawValue }
        var genreID: String? { self == .shows ? "83" : self == .movies ? "34399" : nil }
    }

    /// The only thing the user is told when Netflix stops accepting something. The cause
    /// goes to the log (stderr), not the screen.
    static let serverChanged = "Server sided changes happened, and this request now fails"

    let bridge = Bridge()
    let api: NetflixAPI

    @Published var phase: Phase = .launching
    @Published var profiles: [Profile] = []
    @Published var profile: Profile?
    @Published var switchingProfile = false
    @Published var tab: Tab = .home { didSet { if tab != oldValue { loadTabIfNeeded(tab) } } }
    @Published var rows: [Tab: [Row]] = [:]
    @Published var failedTabs: Set<Tab> = []
    @Published var hero: [Tab: Video] = [:]
    @Published var subgenres: [Tab: [Genre]] = [:]
    @Published var genre: [Tab: Genre] = [:]
    @Published var myList: [Video]?
    @Published var detail: DetailState? {
        didSet { if detail == nil, !detailBack.isEmpty { detailBack = [] } }
    }
    /// The show popups left behind by clicking recommendations, oldest first, for the popup's
    /// Back button. Emptied when the popup closes.
    @Published private(set) var detailBack: [DetailState] = []
    @Published var query = "" { didSet { if query != oldValue { scheduleSearch() } } }
    @Published var searchResults: [Video]?
    @Published var searching = false
    @Published var web: WebTarget? {
        didSet { if web?.isWatch != true { mini = false } }
    }
    /// The player shrunk to a corner so the rest of the app can be used.
    @Published private(set) var mini = false
    /// True for the instant the player swaps between full and mini: a black cover fades in, the
    /// player changes size under it, and the cover fades away, which is smoother than resizing
    /// live video in view.
    @Published private(set) var miniSwapping = false
    /// The size being dragged out for the mini player; applied when the drag ends. Kept apart
    /// from the model so a drag redraws only the outline, not every screen.
    let miniResize = MiniResize()

    func setMini(_ on: Bool) {
        guard on != mini, !miniSwapping else { return }
        withAnimation(.easeOut(duration: 0.12)) { miniSwapping = true }
        Task {
            try? await Task.sleep(nanoseconds: 130_000_000)
            mini = on && web?.isWatch == true
            log(mini ? "Mini player on" : "Mini player off")
            withAnimation(.easeIn(duration: 0.2)) { miniSwapping = false }
        }
    }
    /// Width of the mini player, kept between `miniWidths`; its height follows at 16:9.
    static let miniWidths: ClosedRange<CGFloat> = 240...400
    @Published var miniWidth = CGFloat(UserDefaults.standard.object(forKey: "miniWidth") as? Double ?? 400) {
        didSet { UserDefaults.standard.set(Double(miniWidth), forKey: "miniWidth") }
    }
    @Published var art: [String: Art] = [:]
    /// For shows in the hero banners: the episode each would resume at, by show id.
    @Published var heroResume: [String: Video] = [:]
    /// "Last day to watch" lines, by title id, for titles about to leave Netflix.
    @Published var lastDay: [String: String] = [:]
    @Published var listOverride: [String: Bool] = [:]
    @Published var thumbOverride: [String: Int] = [:]
    @Published var toast: String?
    @Published var focusSearch = 0
    @Published var bridgePath = ""
    @Published var streamLimit: StreamLimit?
    @Published var showSettings = false
    /// When on, the profile picked on the "Select Profile" screen is remembered and used
    /// on every launch, skipping that screen. "Switch Profile…" still opens it.
    @Published var rememberProfile = UserDefaults.standard.string(forKey: "autoProfile") != nil {
        didSet { if !rememberProfile { UserDefaults.standard.removeObject(forKey: "autoProfile") } }
    }
    @Published var hideHero = UserDefaults.standard.bool(forKey: "hideHero") {
        didSet { UserDefaults.standard.set(hideHero, forKey: "hideHero") }
    }
    /// What the user has folded away: browse rows by title, settings sections as "settings:Name".
    @Published var collapsed = Set(UserDefaults.standard.stringArray(forKey: "collapsedRows") ?? []) {
        didSet { UserDefaults.standard.set(collapsed.sorted(), forKey: "collapsedRows") }
    }

    func toggleCollapsed(_ key: String) {
        if collapsed.contains(key) { collapsed.remove(key) } else { collapsed.insert(key) }
    }
    @Published var hideProgress = UserDefaults.standard.bool(forKey: "hideProgress") {
        didSet { UserDefaults.standard.set(hideProgress, forKey: "hideProgress") }
    }
    @Published var hideBanners = UserDefaults.standard.bool(forKey: "hideBanners") {
        didSet { UserDefaults.standard.set(hideBanners, forKey: "hideBanners") }
    }
    @Published var bokeh = UserDefaults.standard.bool(forKey: "bokeh") {
        didSet { UserDefaults.standard.set(bokeh, forKey: "bokeh") }
    }
    @Published var blurUnwatched = UserDefaults.standard.bool(forKey: "blurUnwatched") {
        didSet { UserDefaults.standard.set(blurUnwatched, forKey: "blurUnwatched") }
    }

    /// Row titles the user never wants to see. An empty entry is one still being typed.
    @Published var hiddenRows = (UserDefaults.standard.stringArray(forKey: "hiddenRows") ?? []).map { HiddenRow(title: $0) } {
        didSet {
            hiddenKeys = Self.keys(hiddenRows)
            UserDefaults.standard.set(hiddenRows.map(\.title).filter { !Self.rowKey($0).isEmpty }, forKey: "hiddenRows")
        }
    }
    private lazy var hiddenKeys = Self.keys(hiddenRows)
    private static func keys(_ rows: [HiddenRow]) -> Set<String> { Set(rows.map { rowKey($0.title) }.filter { !$0.isEmpty }) }
    private static func rowKey(_ title: String) -> String { title.trimmingCharacters(in: .whitespaces).lowercased() }

    func hideRow(titled title: String) {
        if shows(title) { hiddenRows.append(HiddenRow(title: title)) }
    }

    private func shows(_ title: String) -> Bool { !hiddenKeys.contains(Self.rowKey(title)) }

    /// Whether a browse row survives the Hiding settings.
    func shows(_ row: Row) -> Bool {
        // Netflix marks its live and upcoming events row (WWE and the like) with this type.
        if hideLiveRow, row.context.contains("liveandupcoming") { return false }
        return shows(row.title)
    }

    @Published var hideLiveRow = UserDefaults.standard.bool(forKey: "hideLiveRow") {
        didSet { UserDefaults.standard.set(hideLiveRow, forKey: "hideLiveRow") }
    }
    @Published var autoplayNext = UserDefaults.standard.object(forKey: "autoplayNext") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoplayNext, forKey: "autoplayNext") }
    }
    @Published var captions = CaptionMode(rawValue: UserDefaults.standard.string(forKey: "captions") ?? "") ?? .original {
        didSet { UserDefaults.standard.set(captions.rawValue, forKey: "captions") }
    }

    /// Netflix's page is on screen only for sign-in. Once sign-in leaves the login pages,
    /// the splash covers Netflix's own "who's watching" screen until the app takes over.
    var showsBridge: Bool {
        phase == .signedOut && !(bridgePath.hasPrefix("/browse") || bridgePath.lowercased().hasPrefix("/profiles"))
    }

    private var lastPlayed: Video?
    private var loadingTabs: Set<Tab> = []
    private var artTasks: [String: Task<[String], Never>] = [:]
    private var rowLoading: Set<String> = []
    private var searchTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var checkingSignIn = false

    init() {
        api = NetflixAPI(bridge: bridge)
        bridge.onPath = { [weak self] path in self?.bridgePath = path }
        bridge.onFinish = { [weak self] in self?.checkSignedIn() }
    }

    func log(_ line: String, _ level: Log.Level = .info) { Log.write(line, level) }

    func say(_ message: String) {
        // Slides up and fades in; leaves the same way in reverse.
        withAnimation(Theme.appear) { toast = message }
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled { withAnimation(Theme.appear) { toast = nil } }
        }
    }

    /// Every Netflix-side failure ends here: log the cause, show the one toast. An expired
    /// session goes back to sign-in instead.
    func fail(_ what: String, _ error: Error? = nil) {
        log("\(what)\(error.map { ": \($0.localizedDescription)" } ?? "")", .fail)
        if case .unauthorized? = error as? APIError {
            Task { await evaluateSession() }
        } else {
            say(Self.serverChanged)
        }
    }

    // MARK: Session

    func start() async {
        phase = .launching
        log("Opening netflix.com")
        await bridge.load("/browse")
        await evaluateSession()
    }

    private func evaluateSession() async {
        web = nil; detail = nil
        let info = await bridge.session()
        log("Session: status=\(info.status ?? "none") api=\(info.base) page=\(URL(string: info.href)?.path ?? "?")")
        if info.isMember {
            await enterProfiles()
        } else {
            phase = .launching
            if !info.href.contains("/login") { await bridge.load("/login") }
            phase = .signedOut
            startPolling()
        }
    }

    /// Runs the moment a page finishes loading, so a finished sign-in is picked up at once.
    private func checkSignedIn() {
        guard phase == .signedOut, !checkingSignIn else { return }
        checkingSignIn = true
        Task {
            defer { checkingSignIn = false }
            guard await bridge.session().isMember, phase == .signedOut else { return }
            log("Signed in")
            await enterProfiles()
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled, phase == .signedOut {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, phase == .signedOut else { return }
                checkSignedIn()
            }
        }
    }

    private func enterProfiles(auto: Bool = true) async {
        pollTask?.cancel()
        phase = .launching
        guard await api.canary() else {
            phase = .failed
            fail("API check")
            return
        }
        var list = await api.profiles()
        let info = await bridge.session()
        if list.isEmpty, let guid = info.guid {
            log("Profile list unavailable, continuing with the active profile", .warn)
            list = [Profile(id: guid, name: info.name ?? "Continue")]
        }
        profiles = list
        if auto, let saved = UserDefaults.standard.string(forKey: "autoProfile"), let p = list.first(where: { $0.id == saved }) {
            log("Using the remembered profile")
            await select(p)
            if phase == .browsing { return }
        }
        phase = .profiles
    }

    func select(_ p: Profile) async {
        guard !switchingProfile else { return }
        switchingProfile = true
        defer { switchingProfile = false }
        if p.id != (await bridge.session().guid) {
            guard await api.switchProfile(p.id) else { fail("profile switch"); return }
        }
        profile = p
        if rememberProfile { UserDefaults.standard.set(p.id, forKey: "autoProfile") }
        enterBrowsing()
    }

    private func enterBrowsing() {
        rows = [:]; hero = [:]; myList = nil; subgenres = [:]; genre = [:]; failedTabs = []
        art = [:]; artTasks = [:]; heroResume = [:]; lastDay = [:]; listOverride = [:]; thumbOverride = [:]; rowLoading = []; loadingTabs = []
        detail = nil; query = ""; searchResults = nil; streamLimit = nil
        api.reset()
        phase = .browsing
        tab = .home
        loadTabIfNeeded(.home)
        // Fetched up front so the Genres pill is already there the first time a tab opens,
        // instead of popping in once that tab's rows load.
        let pid = profile?.id
        for t in [Tab.shows, .movies] {
            guard let root = t.genreID else { continue }
            Task {
                let list = await api.subgenres(root)
                if profile?.id == pid, phase == .browsing, subgenres[t] == nil { subgenres[t] = list }
            }
        }
    }

    func switchProfiles() {
        web = nil; detail = nil
        Task { await enterProfiles(auto: false) }
    }

    func signOut() {
        web = nil; detail = nil
        Task {
            log("Signing out")
            phase = .launching
            await bridge.load("/SignOut")
            profile = nil
            await evaluateSession()
        }
    }

    // MARK: Browsing

    func loadTabIfNeeded(_ t: Tab) {
        if t == .myList ? myList == nil : rows[t] == nil { reload(t) }
    }

    func reload(_ t: Tab) {
        guard phase == .browsing, !loadingTabs.contains(t) else { return }
        loadingTabs.insert(t)
        failedTabs.remove(t)
        Task {
            defer { loadingTabs.remove(t) }
            do {
                if t == .myList { try await loadMyList() } else { try await loadRows(t) }
            } catch {
                failedTabs.insert(t)
                fail("loading \(t.rawValue)", error)
                // Back to the main screen when there is one to go back to.
                if t != .home, tab == t, rows[.home] != nil { tab = .home }
            }
        }
    }

    private func visible(_ list: [Row]) -> [Row] {
        list.filter { $0.context != "billboard" && !$0.title.isEmpty }
    }

    private func loadRows(_ t: Tab) async throws {
        let base: [Any]
        if let gid = genre[t]?.id ?? t.genreID {
            base = ["genres", Int(gid) ?? gid, "rw"]
            if subgenres[t] == nil, let root = t.genreID { subgenres[t] = await api.subgenres(root) }
        } else {
            base = ["loco"]
        }
        let list = try await api.rows(base: base)
        log("\(t.rawValue): \(list.count) rows")
        guard !list.isEmpty else { throw APIError.bad("no rows") }
        var banner: Video?
        if let b = list.first(where: { $0.context == "billboard" }) {
            banner = try? await api.listVideos(b.id, count: 3).first
        }
        for r in list { rowLoading.remove(t.rawValue + r.id) }
        hero[t] = banner
        if let banner { artTask(banner.id); lookUpResume(banner) }
        rows[t] = visible(list)
    }

    /// Loads a row's titles, and the next few open rows below it too, so a row that turns out
    /// empty is already gone before it scrolls into view. Otherwise it vanished under you at
    /// the bottom of the page, and the rows below it jumped up.
    func loadRow(_ t: Tab, _ rowID: String) {
        guard let list = rows[t], let idx = list.firstIndex(where: { $0.id == rowID }) else { return }
        fetchRow(t, rowID)
        for r in list[(idx + 1)...].lazy.filter({ self.shows($0) && !self.collapsed.contains($0.title) }).prefix(3) {
            fetchRow(t, r.id)
        }
    }

    private func fetchRow(_ t: Tab, _ rowID: String) {
        let key = t.rawValue + rowID
        guard let idx = rows[t]?.firstIndex(where: { $0.id == rowID }), rows[t]?[idx].videos == nil,
              !rowLoading.contains(key) else { return }
        rowLoading.insert(key)
        Task {
            var vids: [Video] = []
            do { vids = try await api.listVideos(rowID) } catch { fail("row \(rowID)", error) }
            guard let i = rows[t]?.firstIndex(where: { $0.id == rowID }) else { return }
            rows[t]?[i].videos = vids
            if hero[t] == nil, let h = vids.first(where: { !$0.isEpisode }) {
                hero[t] = h
                artTask(h.id)
                lookUpResume(h)
            }
        }
    }

    /// After playback: pick up new "Continue Watching" positions without rebuilding the
    /// screen. Rows that are already loaded keep their videos.
    private func refreshHome() {
        guard phase == .browsing, let old = rows[.home] else { return }
        Task {
            guard let list = try? await api.rows(base: ["loco"]) else { return }
            var fresh = visible(list)
            for i in fresh.indices {
                if fresh[i].context == "continueWatching" {
                    fresh[i].videos = try? await api.listVideos(fresh[i].id)
                } else {
                    fresh[i].videos = old.first { $0.id == fresh[i].id }?.videos
                }
                if fresh[i].videos == nil { rowLoading.remove(Tab.home.rawValue + fresh[i].id) }
            }
            if phase == .browsing, !fresh.isEmpty { rows[.home] = fresh }
        }
    }

    private func loadMyList() async throws {
        if rows[.home] == nil { try await loadRows(.home) }
        if let q = rows[.home]?.first(where: { $0.context == "queue" }) {
            myList = try await api.listVideos(q.id, count: 100)
        } else {
            myList = []
        }
    }

    func setGenre(_ g: Genre?, for t: Tab) {
        genre[t] = g
        rows[t] = nil
        reload(t)
    }

    /// Whether the hero's Play button picks up something already started.
    func heroResumable(_ v: Video) -> Bool { DetailState.resumable(v, at: heroResume[v.id]) }

    private func lookUpResume(_ v: Video) {
        guard v.isShow else { return }
        Task {
            let episode = await api.current(v.id)
            if hero.values.contains(where: { $0.id == v.id }) { heroResume[v.id] = episode }
        }
    }

    // MARK: Search

    private func scheduleSearch() {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { searchResults = nil; searching = false; return }
        searching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            var found: [Video] = []
            do {
                found = try await api.search(q)
            } catch {
                if !Task.isCancelled { fail("search", error) }
            }
            guard !Task.isCancelled else { return }
            log("Search “\(q)”: \(found.count) results")
            searchResults = found
            searching = false
        }
    }

    // MARK: Art

    func artFor(_ v: Video) -> Art { (art[v.id] ?? Art()).or(v.art) }

    /// Banner and detail extras for a title: wide backdrop, logo, My List and rating state.
    /// Returns the "more like this" ids. A failed lookup is retried next time it is asked for.
    @discardableResult
    func artTask(_ id: String) -> Task<[String], Never> {
        if let t = artTasks[id] { return t }
        let t = Task { () -> [String] in
            async let wide = api.backdrop(id)
            guard var d = await api.detailModal(id) else {
                if let w = await wide { art[id] = Art(backdrop: w) }
                artTasks[id] = nil
                return []
            }
            if let w = await wide { d.art.backdrop = w }
            if d.art != Art() { art[id] = d.art }
            if let day = d.lastDay { lastDay[id] = day }
            if let listed = d.inMyList, listOverride[id] == nil { listOverride[id] = listed }
            if let thumb = d.thumb, thumbOverride[id] == nil { thumbOverride[id] = thumb }
            return d.similars
        }
        artTasks[id] = t
        return t
    }

    // MARK: Detail

    func openDetail(_ v: Video) {
        // Opened from another popup (a recommendation): that one is kept to go back to.
        if let open = detail, open.video.id != v.id { detailBack.append(open) }
        detail = DetailState(video: v)
        loadTitle(v)
        loadSimilars(v.id)
    }

    /// Back to the popup the current one was opened from, as it was left.
    func backDetail() {
        guard let previous = detailBack.popLast() else { return }
        detail = previous
        // Anything still loading when it was left was dropped, so that part is fetched again.
        if previous.video.isShow, !previous.seasonsLoaded {
            loadTitle(previous.video)
        } else if previous.loadingEpisodes, let season = previous.season {
            selectSeason(season)
        }
        if previous.similars.isEmpty { loadSimilars(previous.video.id) }
    }

    private func loadTitle(_ v: Video) {
        let id = v.id
        Task {
            do {
                if let full = try await api.video(id), detail?.video.id == id {
                    detail?.video = full.filling(from: v)
                }
                guard detail?.video.id == id, detail?.video.isShow == true else { return }
                Task {
                    let episode = await api.current(id)
                    if detail?.video.id == id { detail?.resume = episode }
                }
                let seasons = try await api.seasons(id)
                guard detail?.video.id == id else { return }
                detail?.seasons = seasons
                detail?.seasonsLoaded = true
                if let first = seasons.first { selectSeason(first) }
            } catch {
                guard detail?.video.id == id else { return }
                detail = nil
                fail("title \(id)", error)
            }
        }
    }

    private func loadSimilars(_ id: String) {
        let extras = artTask(id)
        Task {
            let ids = await extras.value
            guard !ids.isEmpty, let vids = try? await api.videos(ids: Array(ids.prefix(12))),
                  detail?.video.id == id else { return }
            detail?.similars = vids
        }
    }

    /// `fromPill`: the season pills were clicked, so their highlight is gliding over (`Theme.shift`, 0.22 s).
    /// Building a season's rows stalls drawing for a few frames (measured: about 55 ms), which
    /// made the glide stutter whenever Netflix answered quickly, so the rows are held back
    /// until the glide is over.
    func selectSeason(_ s: Season, fromPill: Bool = false) {
        guard let id = detail?.video.id else { return }
        detail?.season = s
        detail?.episodes = []
        detail?.loadingEpisodes = true
        Task {
            async let glide: Void? = fromPill ? try? Task.sleep(nanoseconds: 300_000_000) : nil
            var eps: [Video] = []
            do { eps = try await api.episodes(s) } catch { fail("episodes of season \(s.id)", error) }
            _ = await glide
            guard detail?.video.id == id, detail?.season == s else { return }
            detail?.episodes = eps
            detail?.loadingEpisodes = false
        }
    }

    // MARK: Actions

    func inList(_ v: Video) -> Bool { listOverride[v.id] ?? v.inMyList }
    func thumb(_ v: Video) -> Int { thumbOverride[v.id] ?? v.thumb }

    func toggleMyList(_ v: Video) {
        let add = !inList(v)
        listOverride[v.id] = add
        Task {
            if await api.setMyList(v, add: add) {
                say(add ? "Added to My List" : "Removed from My List")
                if add { myList?.insert(v, at: 0) } else { myList?.removeAll { $0.id == v.id } }
            } else {
                listOverride[v.id] = !add
                fail("My List change")
            }
        }
    }

    func rate(_ v: Video, _ rating: Int) {
        let old = thumb(v)
        let new = old == rating ? 0 : rating
        thumbOverride[v.id] = new
        Task {
            if !(await api.setThumb(v, rating: new)) {
                thumbOverride[v.id] = old
                fail("rating")
            }
        }
    }

    // MARK: Player and account page

    func play(_ v: Video) {
        lastPlayed = v
        streamLimit = nil
        let request = UUID()
        playRequest = request
        guard v.isShow else {
            open(v.id, title: (v.isEpisode ? detail?.video.title : nil) ?? v.title)
            return
        }
        // A show starts at the episode Netflix has lined up for this profile. A Play pressed
        // on something else while this is looked up wins.
        Task {
            let id = await api.current(v.id)?.id ?? v.id
            if playRequest == request { open(id, title: v.title) }
        }
    }
    private var playRequest = UUID()

    private func open(_ id: String, title: String) {
        guard let url = URL(string: Bridge.origin + "/watch/" + id) else { return }
        mini = false
        miniResize.draft = nil
        web = WebTarget(url: url, isWatch: true, title: title)
    }

    /// The player page stopped working: back to the main screen with the toast. The one
    /// exception is the account's screen limit, which gets its own card.
    func playerFailed(_ problem: WebController.Problem) {
        guard web?.isWatch == true else { return }
        web = nil
        switch problem {
        case .streamLimit(let code):
            log("Screen limit reached \(code)", .warn)
            streamLimit = StreamLimit(code: code, video: lastPlayed)
        case .broken(let why):
            fail("player: \(why)")
        }
        afterPlayback()
    }

    /// New watch positions: "Continue Watching" on Home, and the info card if one is open
    /// (its Resume/Play label, the episode list and the title's own progress).
    private func afterPlayback() {
        refreshHome()
        for h in hero.values { lookUpResume(h) }
        guard let open = detail else { return }
        let id = open.video.id
        Task {
            if let full = try? await api.video(id), detail?.video.id == id {
                detail?.video = full.filling(from: open.video)
            }
            guard open.video.isShow else { return }
            let episode = await api.current(id)
            if detail?.video.id == id { detail?.resume = episode }
            if let season = detail?.season, let eps = try? await api.episodes(season),
               detail?.video.id == id, detail?.season == season {
                detail?.episodes = eps
            }
        }
    }

    func retryPlayback() {
        let video = streamLimit?.video
        streamLimit = nil
        if let video { play(video) }
    }

    func openAccount() {
        guard let url = URL(string: Bridge.origin + "/account") else { return }
        streamLimit = nil
        web = WebTarget(url: url, isWatch: false, title: "Account")
    }

    func closeWeb() {
        guard let target = web else { return }
        web = nil
        if target.isWatch { afterPlayback() }
    }
}
