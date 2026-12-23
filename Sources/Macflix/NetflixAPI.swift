import Foundation

/// Netflix's website API, based on the requests CastagnaIT's Kodi plugin makes, with the
/// fixes its open issues and pull requests call for:
///  - #1781/#1792: artwork nodes were removed from Falcor and one dead path 404s the whole
///    batch. Art now comes from `itemSummary` (and GraphQL `DetailModal`, #1807), and any
///    404 batch is split until the dead path is isolated and remembered.
///  - #1780/#1787/PR #1783: profile switching moved off `/api/shakti/mre`.
///  - #1795: the authURL token is percent-encoded (done in `Bridge.request`).
///  - My List and ratings: `playlistop` / `setThumbRating` were deleted; they are GraphQL
///    mutations now, with ids read from the page's own scripts.
@MainActor
final class NetflixAPI {
    let bridge: Bridge
    private var dead: Set<String> = []

    private func log(_ line: String, _ level: Log.Level = .info) { Log.write(line, level, .api) }

    init(bridge: Bridge) { self.bridge = bridge }

    func reset() { dead = [] }

    static let evaluatorQuery = "?webp=true&drmSystem=fairplay&isVolatileBillboardsEnabled=true&isTop10Supported=true"
        + "&hasVideoMerchInBob=true&hasVideoMerchInJaw=true&falcor_server=0.1.0&withSize=true&materialize=true"
        + "&original_path=%2Fshakti%2Fmre%2FpathEvaluator"

    static let videoFields: [Any] = ["summary", "title", "synopsis", "queue", "maturity", "runtime", "seasonCount",
                                     "availability", "trackIds", "releaseYear", "userRating", "numSeasonsLabel",
                                     "bookmarkPosition", "itemSummary"]
    static let episodeFields: [Any] = ["summary", "title", "synopsis", "runtime", "bookmarkPosition", "availability",
                                       "itemSummary"]

    private func range(_ from: Int, _ to: Int) -> [String: Int] { ["from": from, "to": to] }
    private func num(_ id: String) -> Any { Int(id).map { $0 as Any } ?? id }

    // MARK: Falcor path requests

    private static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func json(_ any: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: any), let s = String(data: d, encoding: .utf8) else { return "[]" }
        return s
    }

    /// Path with ids blanked out, so a dead field is remembered for every title.
    private func shape(_ path: [Any]) -> String {
        path.map { el -> String in
            if let s = el as? String { return s.rangeOfCharacter(from: .decimalDigits) != nil || s.hasPrefix("|") ? "#" : s }
            if el is NSNumber { return "#" }
            if let a = el as? [Any] { return "[" + a.map { "\($0)" }.joined(separator: ",") + "]" }
            return "{}"
        }.joined(separator: "/")
    }

    /// Splits the last multi-key element of a path in two.
    private func splitKeys(_ path: [Any]) -> [[Any]]? {
        for i in stride(from: path.count - 1, through: 0, by: -1) {
            if let keys = path[i] as? [Any], keys.count > 1 {
                let mid = keys.count / 2
                var a = path, b = path
                a[i] = Array(keys[..<mid])
                b[i] = Array(keys[mid...])
                return [a, b]
            }
        }
        return nil
    }

    func paths(_ paths: [[Any]]) async throws -> JSONGraph {
        let live = paths.filter { !dead.contains(shape($0)) }
        guard !live.isEmpty else { return JSONGraph() }
        return try await evaluate(live, allowRefresh: true)
    }

    private func evaluate(_ paths: [[Any]], allowRefresh: Bool) async throws -> JSONGraph {
        let body = paths.map { "path=" + Self.encode(Self.json($0)) }.joined(separator: "&")
        let res = try await bridge.request("/pathEvaluator" + Self.evaluatorQuery, method: "POST", body: body,
                                           contentType: "application/x-www-form-urlencoded", auth: "form")
        switch res.status {
        case 200:
            guard let o = res.json else { throw APIError.bad("Unreadable answer from Netflix") }
            if let g = (o["jsonGraph"] ?? o["value"]) as? [String: Any] { return JSONGraph(root: g) }
            return JSONGraph()
        case 401, 403:
            guard allowRefresh else { throw APIError.unauthorized }
            log("HTTP \(res.status): refreshing the session and retrying", .warn)
            await bridge.load("/browse")
            return try await evaluate(paths, allowRefresh: false)
        case 400, 404:
            // All-or-nothing batch: halve until the retired path is found, then remember it.
            let parts: [[[Any]]]
            if paths.count > 1 {
                let mid = paths.count / 2
                parts = [Array(paths[..<mid]), Array(paths[mid...])]
            } else if let split = splitKeys(paths[0]) {
                parts = split.map { [$0] }
            } else {
                dead.insert(shape(paths[0]))
                log("Retired path, skipping from now on: \(shape(paths[0]))", .warn)
                return JSONGraph()
            }
            var merged: [String: Any] = [:]
            for part in parts {
                let live = part.filter { !dead.contains(shape($0)) }
                guard !live.isEmpty else { continue }
                merged = JSONGraph.merge(merged, try await evaluate(live, allowRefresh: allowRefresh).root)
            }
            return JSONGraph(root: merged)
        default:
            throw APIError.http(res.status)
        }
    }

    /// One cheap request that must work for the native UI to be usable at all.
    func canary() async -> Bool {
        do {
            let body = "path=" + Self.encode(Self.json(["loco", "componentSummary"]))
            let res = try await bridge.request("/pathEvaluator" + Self.evaluatorQuery, method: "POST", body: body,
                                               contentType: "application/x-www-form-urlencoded", auth: "form")
            log("API check: HTTP \(res.status) from pathEvaluator", res.status == 200 ? .info : .warn)
            return res.status == 200
        } catch {
            log("API check failed: \(error.localizedDescription)", .warn)
            return false
        }
    }

    // MARK: Lists

    private func videos(in g: JSONGraph, base: [String], count: Int) -> [Video] {
        var out: [Video] = []
        var seen = Set<String>()
        for i in 0..<count {
            let candidates = [base + ["\(i)", "reference"], base + ["\(i)"]]
            for c in candidates {
                guard let p = g.canonical(c), p.count >= 2, p[0] == "videos",
                      let v = Video.parse(g, at: Array(p[0...1])), !seen.contains(v.id) else { continue }
                seen.insert(v.id)
                out.append(v)
                break
            }
        }
        return out
    }

    func rows(base: [Any], count: Int = 40) async throws -> [Row] {
        let g = try await paths([base + [range(0, count - 1), "componentSummary"]])
        let sbase = base.map(JSONGraph.key)
        var out: [Row] = []
        var seen = Set<String>()
        for i in 0..<count {
            guard let p = g.canonical(sbase + ["\(i)"]), p.count >= 2, p[0] == "lists", !seen.contains(p[1]) else { continue }
            let s = g.dict(sbase + ["\(i)", "componentSummary"]) ?? [:]
            let title = decodeEntities((s["displayName"] as? String) ?? "")
            let context = (s["context"] as? String) ?? ""
            seen.insert(p[1])
            out.append(Row(id: p[1], title: title, context: context, videos: nil))
        }
        return out
    }

    func listVideos(_ listID: String, count: Int = 40) async throws -> [Video] {
        let base: [Any] = ["lists", listID, range(0, count - 1), "reference"]
        let g = try await paths([base + [Self.videoFields], base + ["boxarts", "_665x375", "jpg"]])
        return videos(in: g, base: ["lists", listID], count: count)
    }

    func subgenres(_ genreID: String) async -> [Genre] {
        guard let g = try? await paths([["genres", num(genreID), "subgenres", range(0, 40), ["id", "name"]]]) else { return [] }
        return (0...40).compactMap { i in
            let p = ["genres", genreID, "subgenres", "\(i)"]
            guard let id = g.value(p + ["id"]).map(JSONGraph.key), let name = g.string(p + ["name"]) else { return nil }
            return Genre(id: id, name: decodeEntities(name))
        }
    }

    /// Search moved to GraphQL (the Falcor path now answers with nothing). The query wants
    /// artwork sizes and a declaration of what the client can display; the result is only
    /// used for its ordered ids, which are then filled in through Falcor like every other list.
    func search(_ term: String) async throws -> [Video] {
        let image: [String: Any] = ["artworkType": "SDP", "dimension": ["width": 342, "height": 192]]
        let boxshots: [String: Any] = ["capabilitiesByEntityTreatment": ["pinotStandardBoxshot": ["base": ["canHandleEntityKinds": ["MOVIE", "SHOW"]]]],
                                       "maxTotalEntities": 300]
        var vars: [String: Any] = [
            "pageSize": 48, "searchTerm": term, "eddEnabled": false, "includeEntryPointSectionBackground": false,
            "options": [
                "pageCapabilities": [
                    "base": ["canHandlePlayingCloudGames": false, "maxTotalSections": 24,
                             "capabilitiesBySection": ["pinotGallery": ["base": ["capabilitiesBySectionTreatment": ["pinotStandard": ["base": boxshots]]]]]] as [String: Any],
                    "canHandleComplexSectionId": true, "canSupportPreLaunchGames": false
                ] as [String: Any],
                "session": ["id": UUID().uuidString.lowercased()]
            ] as [String: Any]
        ]
        for name in ["StandardBoxart", "StandardBoxartHighRes", "CloudGameBoxart", "CloudGameBoxartHighRes", "MobileGameBoxart",
                     "PodcastEpisodicStill", "PodcastEpisodicStillHighRes", "PodcastEpisodicLogo", "RankedBoxart",
                     "ContinueWatchingBoxart", "ContinueWatchingBoxartHighRes", "CharacterCircle", "Channel", "ChannelLogo",
                     "EntryPointBackground", "EntryPointLogo", "EntryPointSectionBackground",
                     "MobileGameBoxartHighRes", "SportClipStill", "SportClipStillHighRes"] {
            vars["imageParamsFor" + name] = image
        }
        guard let data = await graphQL("SearchPageQueryResults", vars, fillers: ["ArtworkParams": image, "Boolean": false]) else { throw APIError.bad("search refused") }
        var ids: [String] = []
        func collect(_ any: Any) {
            if let d = any as? [String: Any] {
                if let entity = d["unifiedEntity"] as? [String: Any], let id = entity["videoId"].map(JSONGraph.key), !ids.contains(id) {
                    ids.append(id)
                }
                for (k, v) in d where k != "unifiedEntity" { collect(v) }
            } else if let a = any as? [Any] {
                a.forEach(collect)
            }
        }
        collect(data)
        return try await videos(ids: Array(ids.prefix(48)))
    }

    // MARK: Titles

    func video(_ id: String) async throws -> Video? {
        let g = try await paths([
            ["videos", num(id), Self.videoFields],
            ["videos", num(id), ["boxarts", "interestingMoment"], ["_665x375", "_1920x1080"], "jpg"],
            ["videos", num(id), ["genres", "creators", "directors", "cast"], range(0, 9), ["id", "name"]]
        ])
        return Video.parse(g, at: ["videos", id])
    }

    func videos(ids: [String]) async throws -> [Video] {
        guard !ids.isEmpty else { return [] }
        let g = try await paths([["videos", ids.map(num), Self.videoFields],
                                 ["videos", ids.map(num), "boxarts", "_665x375", "jpg"]])
        return ids.compactMap { Video.parse(g, at: ["videos", $0]) }
    }

    func nowPlaying(_ id: String) async -> NowPlaying? {
        guard let g = try? await paths([["videos", num(id), ["summary", "title"]]]),
              let title = g.string(["videos", id, "title"]) else { return nil }
        let s = g.dict(["videos", id, "summary"]) ?? [:]
        guard (s["type"] as? String) == "episode" else { return NowPlaying(title: decodeEntities(title)) }
        return NowPlaying(season: JSONGraph.int(s["season"]), episode: JSONGraph.int(s["episode"]), title: decodeEntities(title))
    }

    func seasons(_ showID: String) async throws -> [Season] {
        let g = try await paths([["videos", num(showID), "seasonList", range(0, 40), "summary"]])
        return (0...40).compactMap { i in
            guard let s = g.dict(["videos", showID, "seasonList", "\(i)", "summary"]), let id = s["id"] else { return nil }
            return Season(id: JSONGraph.key(id), name: (s["name"] as? String) ?? "Season \(i + 1)",
                          count: JSONGraph.int(s["length"]) ?? 0)
        }
    }

    /// The episode Netflix has lined up next for this profile in a show: the one in progress,
    /// or the one after the last finished. Nil when Netflix has nothing to say.
    func current(_ showID: String) async -> Video? {
        guard let g = try? await paths([["videos", num(showID), "current", Self.episodeFields]]),
              let at = g.canonical(["videos", showID, "current"]), var v = Video.parse(g, at: at) else { return nil }
        v.type = "episode"
        return v
    }

    func episodes(_ season: Season) async throws -> [Video] {
        let n = min(max(season.count, 1), 120)
        let count = season.count > 0 ? n : 40
        let g = try await paths([["seasons", num(season.id), "episodes", range(0, count - 1), Self.episodeFields],
                                 ["seasons", num(season.id), "episodes", range(0, count - 1), "interestingMoment", "_665x375", "jpg"]])
        // Episodes that haven't come out yet are left out: a start date still to come, or, when
        // Netflix gives no date, marked unplayable.
        let now = Date()
        return videos(in: g, base: ["seasons", season.id, "episodes"], count: count).compactMap {
            if $0.availableFrom.map({ $0 > now }) ?? !$0.playable { return nil }
            var v = $0
            v.type = "episode"
            return v
        }
    }

    // MARK: GraphQL

    /// Persisted-query ids, read from Netflix's own page scripts so they stay current.
    /// The values here are only the fallback (as of November 2026).
    private var queryIDs: [String: String] = [:]
    private static let knownQueryIDs = [
        "DetailModal": "e5748389-c3b9-496e-bcea-64883cff1e87",
        "AddToPlaylist": "5426b5a2-bb59-4b4a-a1f1-d04290c1160f",
        "RemoveFromPlaylist": "480bd380-1207-41b6-ae7e-85471893cfc0",
        "SetEntityThumbRating": "699dce5b-9632-493d-9b6a-5b2713c4769a",
        "SearchPageQueryResults": "97849a91-cfb1-4ee1-b798-8965ca20d643"
    ]

    private func queryID(_ operation: String) async -> String? {
        if queryIDs.isEmpty {
            let script = """
            const found = {};
            for (const s of [...document.scripts].map(s => s.src).filter(Boolean)) {
              try {
                const t = await (await fetch(s)).text();
                const re = /(\\w+)Document=\\{__meta__:\\{q:"([0-9a-f-]{36})"/g;
                let m; while ((m = re.exec(t))) found[m[1]] = m[2];
              } catch (e) {}
            }
            return JSON.stringify(found);
            """
            if let raw = try? await bridge.js(script), let d = raw.data(using: .utf8),
               let map = (try? JSONSerialization.jsonObject(with: d)) as? [String: String], !map.isEmpty {
                queryIDs = map
                log("Read \(map.count) GraphQL operation ids from Netflix's page")
            } else {
                queryIDs = Self.knownQueryIDs
                log("Couldn't read GraphQL ids from the page, using built-in ones", .warn)
            }
        }
        return queryIDs[operation] ?? Self.knownQueryIDs[operation]
    }

    /// Netflix reports GraphQL failures as HTTP 200 with an `errors` array. It adds required
    /// variables to its queries now and then, and names one missing variable per refusal:
    /// `fillers` says what to send for those, by type, and the request is then tried again.
    private func graphQL(_ operation: String, _ variables: [String: Any], fillers: [String: Any] = [:]) async -> [String: Any]? {
        guard let id = await queryID(operation) else { return nil }
        let body = Self.json(["operationName": operation, "variables": variables,
                              "extensions": ["persistedQuery": ["id": id, "version": 102] as [String: Any]]] as [String: Any])
        guard let res = try? await bridge.request("/graphql", method: "POST", body: body,
                                                  contentType: "application/json", useBase: false) else { return nil }
        if res.status == 200, let o = res.json, (o["errors"] as? [Any] ?? []).isEmpty, let data = o["data"] as? [String: Any] {
            return data
        }
        if let missing = res.body.firstMatch(of: #/Variable '(\w+)' has coerced Null value for NonNull type '(\w+)!'/#),
           let filler = fillers[String(missing.2)], variables[String(missing.1)] == nil {
            log("GraphQL \(operation) now needs \(missing.1), adding it", .warn)
            return await graphQL(operation, variables.merging([String(missing.1): filler]) { old, _ in old }, fillers: fillers)
        }
        log("GraphQL \(operation) refused: HTTP \(res.status) \(res.body.prefix(160))", .warn)
        return nil
    }

    struct TitleExtras {
        var art = Art()
        var similars: [String] = []
        var inMyList: Bool?
        var thumb: Int?
        /// "Last day to watch - 31 December", for a title about to leave Netflix.
        var lastDay: String?
    }

    static let thumbNames = ["THUMBS_UNRATED", "THUMBS_DOWN", "THUMBS_UP", "THUMBS_WAY_UP"]

    /// `DetailModal`: logo and card art, "more like this" ids, My List and rating state.
    func detailModal(_ id: String) async -> TitleExtras? {
        guard let n = Int(id), let data = await graphQL("DetailModal", [
            "opaqueImageFormat": "JPG", "transparentImageFormat": "PNG", "videoMerchEnabled": true,
            "fetchPromoVideoOverride": false, "hasPromoVideoOverride": true, "promoVideoId": 0,
            "videoMerchContext": "BROWSE", "isLiveEpisodic": false, "includeCroppedLogo": false,
            "checkLinearChannel": true, "textEvidenceUiContext": "ODP", "artworkContext": [String: Any](),
            "videoId": n, "unifiedEntityId": "Video:\(n)"
        ]) else { return nil }
        var extras = TitleExtras(art: Art.mine(detailModal: data, videoID: id), similars: Self.similarIDs(in: data, excluding: id))
        if let entity = (data["unifiedEntities"] as? [[String: Any]])?.first {
            extras.inMyList = entity["isInPlaylist"] as? Bool
            extras.thumb = (entity["thumbRating"] as? String).flatMap { Self.thumbNames.firstIndex(of: $0) }
            extras.lastDay = (entity["taglineMessages"] as? [[String: Any]])?
                .first { $0["typedClassification"] as? String == "EXPIRY_MESSAGE" }
                .flatMap { $0["tagline"] as? String }.map(Self.lastDay)
        }
        return extras
    }

    /// Netflix's "Last day to watch on Netflix: December 31" as "Last day to watch - 31 December".
    /// Any other wording (another language, say) is kept as it came.
    private static func lastDay(_ message: String) -> String {
        guard let m = message.wholeMatch(of: #/(.+) on Netflix: (\p{L}+) (\d{1,2})/#) else { return message }
        return "\(m.1) - \(m.3) \(m.2)"
    }

    func setMyList(_ video: Video, add: Bool) async -> Bool {
        var vars: [String: Any] = ["entityId": "Video:\(video.id)"]
        if let t = video.trackId { vars["trackId"] = String(t) }
        return await graphQL(add ? "AddToPlaylist" : "RemoveFromPlaylist", vars) != nil
    }

    func setThumb(_ video: Video, rating: Int) async -> Bool {
        var vars: [String: Any] = ["entityId": "Video:\(video.id)", "rating": Self.thumbNames[max(0, min(3, rating))]]
        if let t = video.trackId { vars["trackId"] = t }
        return await graphQL("SetEntityThumbRating", vars) != nil
    }

    /// Full-size backdrop straight from Falcor.
    func backdrop(_ id: String) async -> URL? {
        guard let g = try? await paths([["videos", num(id), ["interestingMoment", "boxarts"], "_1920x1080", "jpg"]]) else { return nil }
        return Art.validURL(g.dict(["videos", id, "interestingMoment", "_1920x1080", "jpg"])?["url"])
            ?? Art.validURL(g.dict(["videos", id, "boxarts", "_1920x1080", "jpg"])?["url"])
    }

    private static func similarIDs(in data: Any, excluding: String) -> [String] {
        var subtree: Any?
        func find(_ any: Any) {
            guard subtree == nil else { return }
            if let d = any as? [String: Any] {
                if let s = d["similars"], !(s is NSNull) { subtree = s; return }
                for v in d.values { find(v) }
            } else if let a = any as? [Any] {
                for v in a { find(v) }
            }
        }
        find(data)
        guard let subtree else { return [] }
        var ids: [String] = []
        func collect(_ any: Any) {
            if let d = any as? [String: Any] {
                var id: String?
                if let v = d["videoId"], !(v is NSNull) { id = JSONGraph.key(v) }
                else if let e = d["unifiedEntityId"] as? String { id = e.components(separatedBy: ":").last }
                if let id, Int(id) != nil, id != excluding, !ids.contains(id) { ids.append(id) }
                for v in d.values { collect(v) }
            } else if let a = any as? [Any] {
                for v in a { collect(v) }
            } else if let n = any as? NSNumber, !(any is Bool) {
                let id = n.stringValue
                if id.count >= 6, id != excluding, !ids.contains(id) { ids.append(id) }
            }
        }
        collect(subtree)
        return ids
    }

    // MARK: Profiles

    func profiles() async -> [Profile] {
        guard let g = try? await paths([
            ["profilesList", ["to": 5], "summary"],
            ["profilesList", ["to": 5], "avatar", "images", "byWidth", 320]
        ]) else { return [] }
        return (0..<8).compactMap { i in
            guard let s = g.dict(["profilesList", "\(i)", "summary"]), let guid = s["guid"] as? String,
                  (s["isPinLocked"] as? Bool) != true else { return nil }   // PIN-locked profiles aren't supported
            var avatar: URL?
            let node = g.value(["profilesList", "\(i)", "avatar", "images", "byWidth", "320"])
            if let u = node as? String { avatar = URL(string: u) }
            else if let d = node as? [String: Any], let u = (d["value"] ?? d["url"]) as? String { avatar = URL(string: u) }
            return Profile(id: guid, name: decodeEntities((s["profileName"] as? String) ?? "Profile"), avatar: avatar)
        }
    }

    /// Switches the active profile through the site's memberapi address (the plugin's
    /// `/api/shakti/mre/profiles/switch` is gone), then reloads the page for a fresh session.
    func switchProfile(_ guid: String) async -> Bool {
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        guard let res = try? await bridge.request("/profiles/switch?switchProfileGuid=\(guid)&_=\(ts)", auth: "query") else { return false }
        log("Profile switch: HTTP \(res.status)")
        guard res.status == 200 else { return false }
        await bridge.load("/browse")
        return await bridge.session().guid == guid
    }
}
