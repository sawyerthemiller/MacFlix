import WebKit

/// Every style rule the app lays over Netflix's own pages lives here, and every page gets
/// its rules through `script(_:)`.
///
/// Conventions: things the app replaces or doesn't want are removed with `display: none`.
/// The one exception is the player's controls, which are made invisible instead, because
/// the native controls still read and click them.
enum PageStyle {
    /// On every Netflix page: the app's typeface, which `script(_:)` hands to the page.
    private static let common = """
    * { font-family: Roboto, -apple-system, BlinkMacSystemFont, sans-serif !important; }
    """

    /// Square corners on the pages shown as pages (sign-in and Account Settings).
    private static let square = """
    *, *::before, *::after { border-radius: 0 !important; }
    """

    /// Sign-in: only the fields, the buttons and the page background, with square corners.
    /// The app's own bar sits above the page, so Netflix's logo bar, headings, help menu,
    /// small print and footer all go, as do the code step's "Change" box and resend line.
    /// Alerts stay, so a wrong password still says so. The page never scrolls, its background
    /// picture is flipped so its black end meets the app's bar (`SignInHeader`, also black).
    static let signIn = common + square + """
    body header, body footer, [data-uia="header"], [data-uia="subheader"], button[data-uia^="help-menu"],
    [data-uia="captured-id-container"], [data-uia="resend-code-text"],
    form p:not([role="alert"] p):not([data-uia*="error"] p):not([data-uia*="error"]) { display: none !important; }
    html, body { overflow: hidden !important; }
    div:has(> footer), div:has(> div > footer) { display: none !important; }
    [data-uia="loc"] > div > div::before { transform: scaleY(-1) !important; }
    [data-uia="pin-entry+container"] input { caret-color: transparent !important; }
    """

    /// Account Settings: no "Back to Netflix" (the app has its own Back), no way out through
    /// the logo, no footer, no page titles or section headings (the side list already says where
    /// you are), square corners.
    static let account = common + square + """
    li:has(> [data-uia="account+side-nav+backButton"]), [data-uia="account+side-nav+backButton"],
    [data-uia="account+footer"],
    h1[data-uia$="page-title+heading"], h2[data-uia$="card+label"] { display: none !important; }
    [data-uia="account+header+logo"] { pointer-events: none !important; }
    """

    /// Player: Netflix's controls are invisible, the loading screen is black, the spinner and
    /// loading title are gone, a maturity rating that has had its turn stays away, and the
    /// pointer never changes shape. While the maturity rating is up, a dark fade comes down
    /// from the top of the screen behind it (`.mf-rating-shade`, an element the player script adds
    /// and switches on and off, so it always fades in and out). Once the mini player has been used
    /// on a title, the script marks the page `mf-no-rating` and neither shows again for that title.
    /// While the mini player is on, the page is marked `mf-mini` and captions are hidden.
    /// Captions have no text shadow; each block of them sits on a rounded see-through black
    /// box, the same black as the circle behind the play button shown while paused.
    /// Toward the end of an episode Netflix swaps its controls for a back button and big
    /// "Watch Credits" / "Next Episode" buttons; those are removed too (the native Next button
    /// clicks Netflix's hidden one).
    static func player(captions: CaptionMode) -> String {
        common + """
        .watch-video--back-container, .watch-video--flag-container, .watch-video--bottom-controls-container,
        .watch-video--skip-content, .watch-video--evidence-overlay-container, [data-uia="controls-standard"]
        { opacity: 0 !important; pointer-events: none !important; }
        .nf-loading-spinner, .watch-video--loading-view .top-left-controls, [data-mf-rating-done] { display: none !important; }
        [data-uia="control-nav-back"], [aria-label="Back to Browse" i], a[href$="/browse"],
        [data-uia^="next-episode-seamless-button"], [data-uia^="watch-credits-seamless-button"] { display: none !important; }
        html, body, #appMountPoint, .watch-video, .watch-video--player-view, .watch-video--loading-view { background: #000 !important; }
        * { cursor: default !important; }
        .mf-rating-shade { position: fixed; top: 0; left: 0; right: 0; height: 45vh; pointer-events: none;
          opacity: 0; transition: opacity 0.5s ease;
          background: linear-gradient(to bottom, rgba(0,0,0,0.8) 0%, rgba(0,0,0,0.45) 45%, rgba(0,0,0,0) 100%); }
        .mf-rating-shade.on { opacity: 1; }
        html.mf-mini .player-timedtext, html.mf-mini .image-based-timed-text { display: none !important; }
        html.mf-no-rating .watch-video--advisories-container, html.mf-no-rating .mf-rating-shade { display: none !important; }
        .player-timedtext * { text-transform: \(captions.css) !important; text-shadow: none !important; }
        .player-timedtext-text-container { background: rgba(0,0,0,0.45) !important; border-radius: 10px !important;
          padding: 6px 16px !important; }
        """
    }

    /// Gives the page the app's Roboto files, which web pages can't see by themselves. Built from
    /// their bytes rather than an `@font-face` rule, which Netflix's security policy could refuse.
    private static let fonts: String = [("Regular", 400), ("Medium", 500), ("Bold", 700)].compactMap { name, weight in
        guard let url = Bundle.main.url(forResource: "Roboto-\(name)", withExtension: "ttf", subdirectory: "Fonts"),
              let data = try? Data(contentsOf: url) else { return nil }
        return "document.fonts.add(new FontFace('Roboto',Uint8Array.from(atob('\(data.base64EncodedString())'),function(c){return c.charCodeAt(0)}),{weight:'\(weight)'}));"
    }.joined()

    /// A script that adds `css` and the app's typeface to the page before anything is drawn.
    static func script(_ css: String) -> WKUserScript {
        let flat = css.replacingOccurrences(of: "\n", with: " ")
        let quoted = String(data: try! JSONEncoder().encode(flat), encoding: .utf8)!
        let js = "(function(){var s=document.createElement('style');s.textContent=\(quoted);(document.head||document.documentElement).appendChild(s);\(fonts)})();"
        return WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }
}
