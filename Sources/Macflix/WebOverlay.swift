import SwiftUI
import WebKit

struct PlayerTrack: Identifiable, Equatable {
    let id: String
    let name: String
    let on: Bool
}

struct PlayerState: Equatable {
    var ready = false
    var time = 0.0          // milliseconds
    var duration = 0.0
    var paused = false
    var muted = false
    var volume = 1.0
    var busy = true
    var rate = 1.0
    var audio: [PlayerTrack] = []
    var text: [PlayerTrack] = []
    var skipLabel = ""
    var hasNext = false
    var title = ""
    var movieID = ""
    var blocked = false
}

/// What is playing, for the player's title bar.
struct NowPlaying: Equatable {
    var show = ""
    var season: Int?
    var episode: Int?
    var title = ""
}

/// Owns the web view behind the overlay. For playback, WebKit still decodes the video
/// (that is where FairPlay DRM lives), but Netflix's own player chrome is hidden and every
/// control on screen is native, driving Netflix's player API through `window.__mf`.
@MainActor
final class WebController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let webView: WKWebView
    let isWatch: Bool
    @Published var chromeVisible = true
    @Published var state = PlayerState()
    @Published var showTracks = false { didSet { if !showTracks { showChrome() } } }
    @Published var showSpeed = false { didSet { if !showSpeed { showChrome() } } }
    var scrubbing = false
    /// In the mini player the full controls, their keys and the cursor hiding all stand down.
    var mini = false {
        didSet {
            cmd("mini", mini)
            if mini { hideTask?.cancel(); cmd("noRating") } else { showChrome() }
        }
    }
    @Published var nowPlaying: NowPlaying?
    /// Looks up season, episode and title for the id Netflix's player says it is playing.
    var lookup: ((String) async -> NowPlaying?)?
    private var lookedUp = ""
    /// Netflix drops the show name from its page when its own controls time out, so the
    /// first name seen for a title is kept until the title changes.
    private var showName = (id: "", name: "")
    var onLeave: (() -> Void)?
    private func log(_ line: String, _ level: Log.Level = .info) { Log.write(line, level, .web) }
    enum Problem { case streamLimit(String), broken(String) }
    var onProblem: ((Problem) -> Void)?
    /// Local changes (pause, volume, seek) win over the page's reports until this time, so
    /// the controls don't flick back while Netflix catches up.
    private var holdUntil = Date.distantPast
    private var reported = false
    private var urlObservation: NSKeyValueObservation?
    private var mouseMonitor: Any?
    private var keyMonitor: Any?
    private var hideTask: Task<Void, Never>?

    private static let playerScript = """
    (function () {
      if (window.__mf) return;
      var P = function () {
        try {
          var vp = netflix.appContext.state.playerApp.getAPI().videoPlayer;
          var ids = vp.getAllPlayerSessionIds();
          var id = ids.filter(function (i) { return i.indexOf('watch') === 0; })[0] || ids[0];
          return id ? vp.getVideoPlayerBySessionId(id) : null;
        } catch (e) { return null; }
      };
      var q = function (s) { return document.querySelector(s); };
      var tracks = function (list, cur) {
        return (list || []).map(function (t) {
          var name = t.displayName || '';
          if (t.rawTrackType === 'CLOSEDCAPTIONS') name += ' [CC]';
          if (t.channels && t.channels !== '2.0') name += ' (' + t.channels + ')';
          return { id: t.trackId, name: name, on: !!cur && cur.trackId === t.trackId };
        });
      };
      var missing = 0;
      // Whether the next episode may start by itself at the end (the Autoplay setting). When
      // not: the countdown that starts with the credits is cancelled (Netflix's hidden "Watch
      // Credits" button is clicked once per title), and playback pauses just before the end.
      var autoplay = window.__mfAutoplay !== false, creditsFor = null;
      // The title whose rating is switched off because the mini player was used on it
      // (true while the title's id isn't known yet).
      var quiet = null;
      // Netflix's small next-episode control, and the big Next Episode button that replaces it
      // once the credits start (kept hidden on the page, but still clickable).
      var nextSel = '[data-uia="control-next"]', creditsNextSel = '[data-uia^="next-episode-seamless-button"]', nextFor = null;
      // The next-episode control is gone while Netflix's controls are timed out: wake them
      // with a pointer move and click it as soon as it is back.
      var goNext = function (tries) {
        var el = q(nextSel) || q(creditsNextSel);
        if (el) { el.click(); return; }
        if (tries <= 0) return;
        var target = q('[data-uia="player"]') || q('.watch-video--player-view') || document.body;
        target.dispatchEvent(new MouseEvent('mousemove', { bubbles: true, clientX: 200 + tries * 3, clientY: 200 + tries * 3 }));
        setTimeout(function () { goNext(tries - 1); }, 100);
      };
      // The maturity rating shows once per title. Netflix removes it abruptly when the mouse
      // moves, so a copy taken while it was fully shown is faded out in its place. After
      // that the real one is kept hidden for the rest of the title.
      var rating = { id: null };
      // The dark fade behind the rating: our own element, placed just under Netflix's rating,
      // so it fades in and out on our terms however Netflix shows and removes the rating.
      var shade = function (on) {
        var el = q('.mf-rating-shade');
        if (!el && on && rating.parent) {
          el = document.createElement('div');
          el.className = 'mf-rating-shade';
          rating.parent.insertBefore(el, rating.root);
          el.offsetWidth;
        }
        if (el) el.classList.toggle('on', on);
      };
      // The reasons under the rating read "nudity · smoking" instead of "nudity, smoking".
      var dots = function (root) {
        var walk = document.createTreeWalker(root, NodeFilter.SHOW_TEXT), n;
        while ((n = walk.nextNode())) {
          if (n.nodeValue.indexOf(',') >= 0) n.nodeValue = n.nodeValue.replace(/\\s*,\\s*/g, ' \\u00B7 ');
        }
      };
      var sampleRating = function () {
        if (rating.done || !rating.root) return;
        var adv = rating.root.querySelector('.advisory');
        if (adv) {
          rating.opacity = parseFloat(getComputedStyle(adv).opacity);
          if (rating.opacity > 0.95 && !rating.copy) rating.copy = rating.root.cloneNode(true);
        }
        requestAnimationFrame(sampleRating);
      };
      var checkRating = function () {
        if (rating.done || !rating.root) return;
        if (rating.root.querySelector('.advisory')) {
          if (!rating.seen) { rating.seen = true; sampleRating(); }
          shade(true);
          dots(rating.root);
          return;
        }
        if (!rating.seen) return;
        rating.done = true;
        shade(false);
        rating.observer.disconnect();
        // Still clearly visible when it vanished: it was cut short, so fade the copy out.
        if (rating.copy && rating.opacity > 0.15 && rating.parent) {
          var ghost = rating.copy;
          dots(ghost);   // the copy may have been taken before the reasons were last re-dotted
          ghost.style.transition = 'opacity 0.45s ease';
          ghost.style.opacity = String(rating.opacity);
          ghost.style.pointerEvents = 'none';
          rating.parent.appendChild(ghost);
          requestAnimationFrame(function () { requestAnimationFrame(function () { ghost.style.opacity = '0'; }); });
          setTimeout(function () { ghost.remove(); }, 650);
        }
        rating.root.setAttribute('data-mf-rating-done', '');
      };
      var watchRating = function (id) {
        if (id !== rating.id) {
          if (rating.observer) rating.observer.disconnect();
          Array.prototype.forEach.call(document.querySelectorAll('[data-mf-rating-done]'), function (el) { el.removeAttribute('data-mf-rating-done'); });
          shade(false);
          rating = { id: id };
        }
        if (rating.done) return;
        var root = q('.watch-video--advisories-container:not([data-mf-rating-done])');
        if (root && root !== rating.root) {
          if (rating.observer) rating.observer.disconnect();
          rating.root = root;
          rating.parent = root.parentNode;
          rating.observer = new MutationObserver(checkRating);
          // Text changes too: Netflix rewrites the reasons in place near the end, commas and all.
          rating.observer.observe(root, { subtree: true, childList: true, characterData: true });
        }
        checkRating();
      };
      // A silent tone keeps the audio output running while paused. Without it the output
      // goes to sleep and the first second after resuming comes out quiet.
      try {
        var ctx = new (window.AudioContext || window.webkitAudioContext)();
        var tone = ctx.createOscillator(), gain = ctx.createGain();
        gain.gain.value = 0;
        tone.connect(gain); gain.connect(ctx.destination); tone.start();
      } catch (e) {}
      var clamp = function (p, ms) { return Math.max(0, Math.min(p.getDuration() - 1500, ms)); };
      window.__mf = {
        cmd: function (name, arg) {
          var p = P();
          if (name === 'next') { goNext(20); return; }
          if (name === 'autoplay') { autoplay = !!arg; return; }
          if (name === 'mini') { document.documentElement.classList.toggle('mf-mini', !!arg); return; }
          if (name === 'noRating') { quiet = (p && String(p.getMovieId())) || true; document.documentElement.classList.add('mf-no-rating'); return; }
          if (name === 'click') { var el = q(arg); if (el) el.click(); return; }
          if (!p) return;
          if (name === 'toggle') { if (p.isPaused()) p.play(); else p.pause(); }
          else if (name === 'seek') p.seek(clamp(p, arg));
          else if (name === 'volume') { p.setMuted(false); p.setVolume(Math.max(0, Math.min(1, arg))); }
          else if (name === 'mute') p.setMuted(!p.isMuted());
          else if (name === 'rate') p.setPlaybackRate(arg);
          else if (name === 'audio') { var a = p.getAudioTrackList().filter(function (t) { return t.trackId === arg; })[0]; if (a) p.setAudioTrack(a); }
          else if (name === 'text') { var s = p.getTimedTextTrackList().filter(function (t) { return t.trackId === arg; })[0]; if (s) p.setTimedTextTrack(s); }
          window.__mf.tick();
        },
        tick: function () {
          if (location.pathname.indexOf('/watch') !== 0) return;
          var p = P();
          var skip = q('[data-uia^="player-skip-"]');
          var title = q('[data-uia="video-title"]');
          var s = { ready: false, skip: skip ? (skip.innerText || 'Skip') : '',
                    title: title ? Array.prototype.map.call(title.children, function (c) { return c.innerText || ''; }).filter(Boolean)[0] || '' : '',
                    blocked: !!q('[data-uia^="interrupt-autoplay"]') };
          // Netflix's player API never showed up: tell the app so it can leave.
          missing = p ? 0 : missing + 1;
          if (missing === 80) window.webkit.messageHandlers.macflix.postMessage({ broken: 'player API not found' });
          if (p) {
            try {
              s.ready = true; s.id = String(p.getMovieId()); watchRating(s.id);
              if (quiet === true) quiet = s.id;
              else if (quiet && quiet !== s.id) { quiet = null; document.documentElement.classList.remove('mf-no-rating'); }
              s.time = p.getCurrentTime(); s.duration = p.getDuration();
              s.paused = p.isPaused(); s.muted = p.isMuted(); s.volume = p.getVolume();
              s.busy = !!p.getBusy(); s.rate = p.getPlaybackRate();
              // Netflix only draws its next-episode control while its own controls are up,
              // so remember it per title once seen.
              if (q(nextSel) || q(creditsNextSel)) nextFor = s.id;
              s.next = nextFor === s.id;
              s.audio = tracks(p.getAudioTrackList(), p.getAudioTrack());
              s.text = tracks(p.getTimedTextTrackList(), p.getTimedTextTrack());
              if (!autoplay) {
                var credits = q('[data-uia^="watch-credits-seamless-button"]');
                if (credits && creditsFor !== s.id) { creditsFor = s.id; credits.click(); }
                if (!s.paused && s.duration > 0 && s.duration - s.time < 1500) { p.pause(); s.paused = true; }
              }
            } catch (e) { s.ready = false; }
          }
          window.webkit.messageHandlers.macflixPlayer.postMessage(s);
        }
      };
      setInterval(window.__mf.tick, 250);
    })();
    """

    /// Watches the player page for Netflix's fatal error screen, so it can be shown natively.
    private static let errorWatcher = """
    (function () {
      if (window.__macflixWatch) return; window.__macflixWatch = true;
      setInterval(function () {
        if (!location.pathname.startsWith('/watch') || !document.body) return;
        // Reading the page's text costs a layout pass; a playing video needs no error check.
        var v = document.querySelector('video');
        if (v && !v.paused && v.readyState > 2) return;
        var all = document.body.innerText || '';
        var many = /too many (people|screens|devices|users)|in use on too many|being used on too many|screen limit/i.test(all);
        var el = document.querySelector('.nfp-fatal-error-view, [data-uia="nfplayer-fatal-error"], [data-uia="error-page"]');
        if (!el && !many) return;
        var code = all.match(/\\b[A-Z]{1,5}\\d*(?:-[A-Z0-9]+){1,4}\\b/);
        window.webkit.messageHandlers.macflix.postMessage({ tooMany: many, code: code ? code[0] : '' });
      }, 1000);
    })();
    """

    init(target: WebTarget, captions: CaptionMode, autoplay: Bool) {
        isWatch = target.isWatch
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.userContentController.addUserScript(PageStyle.script(target.isWatch ? PageStyle.player(captions: captions) : PageStyle.account))
        if target.isWatch {
            cfg.userContentController.addUserScript(WKUserScript(source: "window.__mfAutoplay = \(autoplay);", injectionTime: .atDocumentStart, forMainFrameOnly: true))
            cfg.userContentController.addUserScript(WKUserScript(source: Self.playerScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            cfg.userContentController.addUserScript(WKUserScript(source: Self.errorWatcher, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.customUserAgent = Bridge.userAgent
        if target.isWatch {
            // Black before the page paints, so the player never flashes grey while it loads.
            webView.setValue(false, forKey: "drawsBackground")
            webView.underPageBackgroundColor = .black
        }
        webView.allowsBackForwardNavigationGestures = !target.isWatch
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.load(URLRequest(url: target.url))

        if !target.isWatch {
            urlObservation = webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                if (view.url?.path ?? "").hasPrefix("/browse") { DispatchQueue.main.async { self?.onLeave?() } }
            }
        }
        guard target.isWatch else { return }
        cfg.userContentController.add(self, name: "macflix")
        cfg.userContentController.add(self, name: "macflixPlayer")
        // If the page ever leaves the player for Netflix's browse UI, close the player.
        var sawWatch = false
        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] view, _ in
            let path = view.url?.path ?? ""
            if path.hasPrefix("/watch") {
                sawWatch = true
            } else if sawWatch, path.hasPrefix("/browse") || path == "/" || path.hasPrefix("/title") {
                DispatchQueue.main.async { self?.onLeave?() }
            }
        }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.pointerMoved(click: event.type == .leftMouseDown) }
            return event
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }
            return self.handleKey(event.keyCode) ? nil : event
        }
        showChrome()
    }

    // MARK: Player commands

    func cmd(_ name: String, _ arg: Any? = nil) {
        Task {
            _ = try? await webView.callAsyncJavaScript("if (window.__mf) window.__mf.cmd(name, arg);",
                                                       arguments: ["name": name, "arg": arg ?? NSNull()],
                                                       in: nil, contentWorld: .page)
        }
    }

    private func hold() { holdUntil = Date().addingTimeInterval(0.8) }

    func togglePlay() {
        guard state.ready else { return }
        hold()
        state.paused.toggle()
        cmd("toggle")
        showChrome()
    }

    func seek(toMilliseconds ms: Double) {
        hold()
        state.time = max(0, min(state.duration, ms))
        cmd("seek", state.time)
        showChrome()
    }

    func setVolume(_ v: Double) {
        hold()
        state.volume = max(0, min(1, v))
        state.muted = false
        cmd("volume", state.volume)
        showChrome()
    }

    func toggleMute() {
        hold()
        state.muted.toggle()
        cmd("mute")
        showChrome()
    }

    func toggleFullScreen() { webView.window?.toggleFullScreen(nil) }

    private func handleKey(_ code: UInt16) -> Bool {
        guard !mini, !state.blocked else { return false }
        switch code {
        case 49, 40: togglePlay()                                         // space, K
        case 123: seek(toMilliseconds: state.time - 10_000)               // left
        case 124: seek(toMilliseconds: state.time + 10_000)               // right
        case 126: setVolume(state.volume + 0.1)                           // up
        case 125: setVolume(state.volume - 0.1)                           // down
        case 46: toggleMute()                                             // M
        case 3: toggleFullScreen()                                        // F
        case 1:                                                           // S
            if state.skipLabel.isEmpty { return false }
            cmd("click", "[data-uia^=\"player-skip-\"]")
        case 53:                                                          // esc
            if webView.window?.styleMask.contains(.fullScreen) == true { toggleFullScreen() } else { onLeave?() }
        default: return false
        }
        return true
    }

    /// Pointer moves arrive many times a second; the hide timer only needs restarting now and then.
    private var lastWake = Date.distantPast
    private func pointerMoved(click: Bool) {
        guard click || !chromeVisible || Date().timeIntervalSince(lastWake) > 0.2 else { return }
        showChrome()
    }

    func showChrome() {
        guard !mini else { return }
        lastWake = Date()
        if !chromeVisible { withAnimation(Theme.hover) { chromeVisible = true } }
        hideTask?.cancel()
        hideTask = Task {
            // The controls stay up for as long as the video is still loading.
            repeat {
                try? await Task.sleep(nanoseconds: 2_800_000_000)
                guard !Task.isCancelled else { return }
            } while state.busy
            guard !state.paused, !showTracks, !showSpeed, !scrubbing else { return }
            withAnimation(.easeIn(duration: 0.35)) { chromeVisible = false }
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    func stop() {
        hideTask?.cancel()
        urlObservation = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        mouseMonitor = nil
        keyMonitor = nil
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    // MARK: Messages from the page

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any] else { return }
        if message.name == "macflixPlayer" {
            func tracks(_ any: Any?) -> [PlayerTrack] {
                ((any as? [[String: Any]]) ?? []).compactMap {
                    guard let id = $0["id"] as? String else { return nil }
                    return PlayerTrack(id: id, name: ($0["name"] as? String) ?? id, on: ($0["on"] as? Bool) ?? false)
                }
            }
            func num(_ key: String, _ fallback: Double) -> Double { (d[key] as? NSNumber)?.doubleValue ?? fallback }
            var s = PlayerState()
            s.ready = (d["ready"] as? Bool) ?? false
            s.time = num("time", state.time)
            s.duration = num("duration", state.duration)
            s.paused = (d["paused"] as? Bool) ?? false
            s.muted = (d["muted"] as? Bool) ?? false
            s.volume = num("volume", 1)
            s.busy = s.ready ? ((d["busy"] as? Bool) ?? false) : true
            s.rate = num("rate", 1)
            s.audio = tracks(d["audio"])
            s.text = tracks(d["text"])
            s.skipLabel = ((d["skip"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            s.hasNext = (d["next"] as? Bool) ?? false
            s.title = (d["title"] as? String) ?? ""
            s.movieID = (d["id"] as? String) ?? ""
            if s.movieID != showName.id { showName = (s.movieID, "") }
            if showName.name.isEmpty { showName.name = s.title }
            s.title = showName.name
            if !s.movieID.isEmpty, s.movieID != lookedUp, let lookup {
                lookedUp = s.movieID
                let id = s.movieID
                Task {
                    let info = await lookup(id)
                    if lookedUp == id { nowPlaying = info }
                }
            }
            s.blocked = (d["blocked"] as? Bool) ?? false
            if Date() < holdUntil {
                s.paused = state.paused; s.muted = state.muted; s.volume = state.volume; s.time = state.time
            }
            if s != state {
                let wasPaused = state.paused
                state = s
                if s.paused != wasPaused { showChrome() }
            }
            return
        }
        let code = (d["code"] as? String) ?? ""
        if let why = d["broken"] as? String { report(.broken(why)) }
        else if (d["tooMany"] as? Bool) == true { report(.streamLimit(code)) }
        else { report(.broken("Netflix error screen \(code)")) }
    }

    private func report(_ problem: Problem) {
        guard !reported else { return }
        reported = true
        onProblem?(problem)
    }

    // MARK: Web view delegates

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        log("Web view loaded \(webView.url?.path ?? "?")")
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        pageFailed(error)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        pageFailed(error)
    }
    private func pageFailed(_ error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        log("Web view failed: \(error.localizedDescription)", .warn)
        if isWatch { report(.broken("page failed to load")) }
    }

    // WebKit asks its navigation delegate for the WebCrypto master key before the keychain.
    @objc(_webCryptoMasterKeyForWebView:)
    func webCryptoMasterKey(_ webView: WKWebView) -> NSData? { MasterKey.data as NSData }
    @objc(_webCryptoMasterKeyForWebView:completionHandler:)
    func webCryptoMasterKey(_ webView: WKWebView, completionHandler: @escaping (NSData?) -> Void) {
        completionHandler(MasterKey.data as NSData)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        log("Web view process crashed, reloading", .warn)
        webView.reload()
    }

    /// Links that ask for a new window open in this one.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }
}

struct WebOverlay: View {
    let target: WebTarget
    @EnvironmentObject var model: AppModel
    @StateObject private var controller: WebController

    init(target: WebTarget, captions: CaptionMode, autoplay: Bool) {
        self.target = target
        _controller = StateObject(wrappedValue: WebController(target: target, captions: captions, autoplay: autoplay))
    }

    var body: some View {
        VStack(spacing: 0) {
            if !target.isWatch {
                HStack(spacing: 12) {
                    Button { model.closeWeb() } label: { Label("Back", systemImage: "chevron.left") }
                        .buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(target.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.dim)
                    Spacer()
                    Button { controller.webView.reload() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
                }
                .padding(.leading, 84).padding(.trailing, 18)
                .frame(height: 62)
                .background(Theme.bg)
            }
            WebViewHost(webView: controller.webView)
        }
        .background(Color.black)
        .overlay {
            if target.isWatch {
                if model.mini { MiniChrome(controller: controller) } else { PlayerChrome(controller: controller, fallbackTitle: target.title) }
            }
        }
        .onChange(of: model.mini) { _, mini in controller.mini = mini }
        .onChange(of: model.autoplayNext) { _, on in controller.cmd("autoplay", on) }
        .onAppear {
            controller.onLeave = { model.closeWeb() }
            controller.lookup = { await model.api.nowPlaying($0) }
            controller.onProblem = { model.playerFailed($0) }
        }
        .onDisappear { controller.stop() }
    }
}
