import WebKit

struct HTTPResult {
    let status: Int
    let body: String

    var json: [String: Any]? {
        guard let d = body.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }
}

/// A real WebKit page sitting on netflix.com. Sign-in happens on Netflix's own page in
/// this view, and every API call is a same-origin `fetch` made from it, so cookies, TLS
/// and browser identity are exactly what Netflix expects. The app never touches the
/// password and never re-implements the login flow.
@MainActor
final class Bridge: NSObject, ObservableObject, WKNavigationDelegate {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Safari/605.1.15"
    static let origin = "https://www.netflix.com"

    let webView: WKWebView
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var urlObservation: NSKeyValueObservation?
    /// Called with the page's path whenever it changes, and again when a load finishes.
    var onPath: ((String) -> Void)?
    var onFinish: (() -> Void)?

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.mediaTypesRequiringUserActionForPlayback = .all   // no autoplaying trailers behind the UI
        cfg.userContentController.addUserScript(PageStyle.script(PageStyle.signIn))
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800), configuration: cfg)
        webView.customUserAgent = Self.userAgent
        super.init()
        webView.navigationDelegate = self
        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] view, _ in
            let path = view.url?.path ?? ""
            DispatchQueue.main.async { self?.onPath?(path) }
        }
    }

    func load(_ path: String) async {
        guard let url = URL(string: Self.origin + path) else { return }
        webView.load(URLRequest(url: url))
        await waitForLoad()
    }

    /// Waits for the page to finish loading, or gives up after `timeout` seconds.
    private func waitForLoad(timeout: Double = 25) async {
        let id = UUID()
        let timer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self.waiters.removeValue(forKey: id)?.resume()
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in waiters[id] = cont }
        timer.cancel()
    }

    // WebKit asks its navigation delegate for the WebCrypto master key before the keychain.
    @objc(_webCryptoMasterKeyForWebView:)
    func webCryptoMasterKey(_ webView: WKWebView) -> NSData? { MasterKey.data as NSData }
    @objc(_webCryptoMasterKeyForWebView:completionHandler:)
    func webCryptoMasterKey(_ webView: WKWebView, completionHandler: @escaping (NSData?) -> Void) {
        completionHandler(MasterKey.data as NSData)
    }

    private func resumeAll() {
        let pending = waiters
        waiters = [:]
        pending.values.forEach { $0.resume() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        resumeAll()
        onFinish?()
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { resumeAll() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { resumeAll() }

    // MARK: JavaScript

    /// Session facts are read live from the page's own `netflix.reactContext` object,
    /// so there is no HTML scraping to break when the markup changes.
    private static let prelude = """
    function nfctx() {
      const m = (window.netflix && window.netflix.reactContext && window.netflix.reactContext.models) || {};
      const u = (m.userInfo && m.userInfo.data) || {};
      const sd = (m.serverDefs && m.serverDefs.data) || {};
      const api = m.services && m.services.data && m.services.data.memberapi;
      let base = null;
      if (api && typeof api === 'object' && api.path && api.path.length) base = api.path[0];
      else if (typeof api === 'string') base = api;
      if (base) base = base.replace(/^https?:\\/\\/[^/]+/, '').replace(/\\/$/, '');
      if (!base) base = '/nq/website/memberapi/release';
      return { status: u.membershipStatus || null, authURL: u.authURL || null,
               guid: u.userGuid || u.guid || null, name: u.name || null,
               build: sd.BUILD_IDENTIFIER || null, base: base, href: location.href };
    }

    """

    func js(_ body: String, args: [String: Any] = [:]) async throws -> String {
        let result = try await webView.callAsyncJavaScript(Self.prelude + body, arguments: args, in: nil, contentWorld: .page)
        return result as? String ?? ""
    }

    func session() async -> SessionInfo {
        guard let s = try? await js("return JSON.stringify(nfctx());"), let d = s.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return SessionInfo() }
        return SessionInfo(status: o["status"] as? String, authURL: o["authURL"] as? String,
                           guid: o["guid"] as? String, name: o["name"] as? String,
                           base: o["base"] as? String ?? "", href: o["href"] as? String ?? "")
    }

    /// `auth`: where the authURL token goes — "form", "query" or "none".
    /// It is always percent-encoded (the plugin sends it raw, see its issue #1795).
    func request(_ path: String, method: String = "GET", body: String? = nil, contentType: String? = nil,
                 auth: String = "none", useBase: Bool = true) async throws -> HTTPResult {
        let script = """
        const c = nfctx();
        let url = (useBase && !path.startsWith('http')) ? c.base + path : path;
        let b = body;
        const token = c.authURL || '';
        if (addAuth === 'form') b = (b ? b + '&' : '') + 'authURL=' + encodeURIComponent(token);
        if (addAuth === 'query') url += (url.includes('?') ? '&' : '?') + 'authURL=' + encodeURIComponent(token);
        const h = { 'Accept': 'application/json, text/javascript, */*' };
        if (!url.startsWith('http')) {
          h['x-netflix.nq.stack'] = 'prod';
          if (c.guid) h['x-netflix.request.client.user.guid'] = c.guid;
        }
        if (contentType) h['Content-Type'] = contentType;
        const r = await fetch(url, { method: method, credentials: 'include', headers: h,
                                     body: method === 'GET' ? undefined : b });
        const t = await r.text();
        return JSON.stringify({ status: r.status, body: t });
        """
        let raw = try await js(script, args: ["path": path, "useBase": useBase, "method": method,
                                              "body": body ?? "", "contentType": contentType ?? "",
                                              "addAuth": auth])
        guard let d = raw.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let status = o["status"] as? Int else {
            throw APIError.bad("No response from the Netflix page")
        }
        return HTTPResult(status: status, body: o["body"] as? String ?? "")
    }
}

enum APIError: LocalizedError {
    case http(Int)
    case unauthorized
    case bad(String)

    var errorDescription: String? {
        switch self {
        case .http(let code): return "Netflix answered HTTP \(code)"
        case .unauthorized: return "Netflix says the session has expired"
        case .bad(let message): return message
        }
    }
}
