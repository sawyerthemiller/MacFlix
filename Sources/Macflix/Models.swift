import Foundation

struct Art: Equatable {
    var boxart: URL?
    var backdrop: URL?
    var logo: URL?

    /// Prefers `self`, falls back to `other`.
    func or(_ other: Art) -> Art {
        Art(boxart: boxart ?? other.boxart, backdrop: backdrop ?? other.backdrop, logo: logo ?? other.logo)
    }

    static func validURL(_ any: Any?) -> URL? {
        guard let s = any as? String, s.hasPrefix("https://"), s.count < 4096, let u = URL(string: s),
              let host = u.host?.lowercased() else { return nil }
        let ok = ["nflxso.net", "nflximg.net", "nflximg.com", "nflxext.com", "netflix.com"]
            .contains { host == $0 || host.hasSuffix("." + $0) }
        return ok ? u : nil
    }

    /// Since mid-2026 Netflix ships artwork inside the `itemSummary` atom instead of
    /// separate Falcor nodes. Its exact shape varies, so scan it for anything image-like.
    static func mine(itemSummary: [String: Any]) -> Art {
        var best: [String: (Int, URL)] = [:]
        func visit(_ any: Any, _ trail: String) {
            if let d = any as? [String: Any] {
                if let u = validURL(d["url"]) {
                    let hint = (trail + " " + "\(d["artWorkType"] ?? "") \(d["imageKey"] ?? "") \(d["type"] ?? "")").lowercased()
                    let w = JSONGraph.int(d["width"]) ?? 0
                    let kind: String
                    if hint.contains("logo") { kind = "logo" }
                    else if hint.contains("background") || hint.contains("story") || hint.contains("billboard") { kind = "backdrop" }
                    else if hint.contains("boxart") || hint.contains("sdp") { kind = "boxart" }
                    else { kind = "other" }
                    if best[kind] == nil || best[kind]!.0 < w { best[kind] = (w, u) }
                }
                for (k, v) in d { visit(v, trail + "/" + k) }
            } else if let a = any as? [Any] {
                for v in a { visit(v, trail) }
            }
        }
        visit(itemSummary, "")
        return Art(boxart: best["boxart"]?.1 ?? best["other"]?.1, backdrop: best["backdrop"]?.1, logo: best["logo"]?.1)
    }

    /// Artwork from the GraphQL `DetailModal` response: `Image` nodes keyed `<ArtType>|…`,
    /// scoped to the requested title so a promo's still can't win.
    static func mine(detailModal data: Any, videoID: String) -> Art {
        var nodes: [[String: Any]] = []
        func owner(_ d: [String: Any]) -> String? {
            if let v = d["videoId"] { return JSONGraph.key(v) }
            if let e = d["unifiedEntityId"] as? String { return e.components(separatedBy: ":").last }
            return nil
        }
        var sawOwner = false
        func visit(_ any: Any, _ current: String?) {
            if let d = any as? [String: Any] {
                let own = owner(d) ?? current
                if owner(d) != nil { sawOwner = true }
                if (d["__typename"] as? String) == "Image" {
                    var n = d
                    n["__owner"] = own ?? ""
                    nodes.append(n)
                }
                for v in d.values { visit(v, own) }
            } else if let a = any as? [Any] {
                for v in a { visit(v, current) }
            }
        }
        visit(data, nil)
        func pick(_ type: String, minWidth: Int = 0) -> URL? {
            var best: (Int, URL)?
            for n in nodes {
                if sawOwner, (n["__owner"] as? String) != videoID { continue }
                guard (n["key"] as? String ?? "").components(separatedBy: "|").first == type,
                      (n["available"] as? Bool) != false, let u = validURL(n["url"]) else { continue }
                let w = JSONGraph.int(n["width"]) ?? 0
                if w >= minWidth, best == nil || best!.0 < w { best = (w, u) }
            }
            return best?.1
        }
        return Art(boxart: pick("sdp", minWidth: 400),
                   backdrop: pick("StoryArt"),
                   logo: pick("LOGO_BRANDED_HORIZONTAL") ?? pick("LOGO_UNBRANDED_HORIZONTAL"))
    }
}

struct Video: Identifiable, Equatable {
    let id: String
    var title = ""
    var type = "movie"
    var synopsis = ""
    var year: Int?
    var maturity: String?
    var runtime: Int?
    var seasonsLabel: String?
    var matchScore: Int?
    var thumb = 0
    var inMyList = false
    var bookmark: Int?
    var trackId: Int?
    var art = Art()
    var season: Int?
    var episode: Int?
    var playable = true
    /// When Netflix makes it watchable; in the future for an episode that isn't out yet.
    var availableFrom: Date?
    var genres: [String] = []
    var cast: [String] = []
    var creators: [String] = []

    var isShow: Bool { type == "show" }
    var isEpisode: Bool { type == "episode" }

    var progress: Double? {
        guard let b = bookmark, b > 0, let r = runtime, r > 0 else { return nil }
        return min(1, Double(b) / Double(r))
    }

    var runtimeLabel: String? {
        guard let r = runtime, r > 0 else { return nil }
        let m = r / 60
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(max(m, 1))m"
    }

    private static func maturity(_ any: Any?) -> String? {
        guard let d = any as? [String: Any] else { return nil }
        if let r = d["rating"] as? [String: Any] {
            if let v = r["value"] as? String, !v.isEmpty { return v }
            if let v = r["maturityDescription"] as? String, !v.isEmpty { return v }
        }
        if let r = d["rating"] as? String, !r.isEmpty { return r }
        return nil
    }

    static func parse(_ g: JSONGraph, at path: [String]) -> Video? {
        let item = g.dict(path + ["itemSummary"]) ?? [:]
        let summary = g.dict(path + ["summary"]) ?? [:]
        var idValue: String? = (summary["id"] ?? item["id"] ?? item["videoId"]).map(JSONGraph.key)
        if idValue == nil, path.count == 2, path[0] == "videos" { idValue = path[1] }
        guard let id = idValue else { return nil }
        var v = Video(id: id)
        v.title = decodeEntities(g.string(path + ["title"]) ?? (item["title"] as? String) ?? "")
        guard !v.title.isEmpty else { return nil }
        v.type = (summary["type"] as? String) ?? (item["type"] as? String) ?? "movie"
        v.synopsis = decodeEntities(g.string(path + ["synopsis"]) ?? (item["synopsis"] as? String)
                                    ?? (item["contextualSynopsis"] as? [String: Any])?["text"] as? String ?? "")
        v.year = g.int(path + ["releaseYear"]) ?? JSONGraph.int(item["releaseYear"])
        v.maturity = maturity(g.value(path + ["maturity"])) ?? maturity(item["maturity"])
        v.runtime = g.int(path + ["runtime"]) ?? JSONGraph.int(item["runtime"])
        v.seasonsLabel = g.string(path + ["numSeasonsLabel"]) ?? (item["numSeasonsLabel"] as? String)
        if v.seasonsLabel == nil, let n = g.int(path + ["seasonCount"]), n > 0 {
            v.seasonsLabel = n == 1 ? "1 Season" : "\(n) Seasons"
        }
        if let r = g.dict(path + ["userRating"]) ?? (item["userRating"] as? [String: Any]) {
            if let m = JSONGraph.int(r["matchScore"]), m > 0 { v.matchScore = m }
            v.thumb = JSONGraph.int(r["userRating"]) ?? 0
        }
        if let q = g.dict(path + ["queue"]) ?? (item["queue"] as? [String: Any]) {
            v.inMyList = (q["inQueue"] as? Bool) ?? false
        }
        if let b = g.int(path + ["bookmarkPosition"]), b > 0 { v.bookmark = b }
        if let t = g.dict(path + ["trackIds"]) ?? (item["trackIds"] as? [String: Any]) {
            v.trackId = JSONGraph.int(t["trackId"]) ?? JSONGraph.int(t["trackId_jaw"]) ?? JSONGraph.int(t["trackId_jawEpisode"])
        }
        let availability = g.dict(path + ["availability"]) ?? (item["availability"] as? [String: Any])
        if let ms = JSONGraph.int(availability?["availabilityStartTime"]), ms > 0 {
            v.availableFrom = Date(timeIntervalSince1970: Double(ms) / 1000)
        }
        if let p = availability?["isPlayable"] as? Bool {
            v.playable = p
        } else if let p = item["isPlayable"] as? Bool {
            v.playable = p
        }
        v.season = JSONGraph.int(summary["season"])
        v.episode = JSONGraph.int(summary["episode"])
        // Falcor still serves artwork when the path stops at the format (the plugin's
        // trailing "value" key is what Netflix retired).
        func falcorArt(_ node: String, _ size: String) -> URL? {
            Art.validURL(g.dict(path + [node, size, "jpg"])?["url"])
        }
        let mined = Art.mine(itemSummary: item)
        let still = falcorArt("interestingMoment", "_665x375")
        v.art = Art(boxart: (v.type == "episode" ? still : nil) ?? falcorArt("boxarts", "_665x375") ?? still ?? mined.boxart,
                    backdrop: falcorArt("interestingMoment", "_1920x1080") ?? falcorArt("boxarts", "_1920x1080") ?? mined.backdrop,
                    logo: mined.logo)
        func names(_ key: String) -> [String] {
            (0..<10).compactMap { g.string(path + [key, "\($0)", "name"]) }.map(decodeEntities)
        }
        v.genres = names("genres")
        v.cast = names("cast")
        v.creators = names("creators") + names("directors")
        return v
    }

    /// Keeps whatever `self` knows and fills gaps from an earlier copy.
    func filling(from old: Video) -> Video {
        var v = self
        v.art = art.or(old.art)
        if v.synopsis.isEmpty { v.synopsis = old.synopsis }
        if v.trackId == nil { v.trackId = old.trackId }
        if v.bookmark == nil { v.bookmark = old.bookmark }
        if v.matchScore == nil { v.matchScore = old.matchScore }
        return v
    }
}

struct Row: Identifiable, Equatable {
    let id: String
    var title: String
    var context: String
    var videos: [Video]?
}

struct Season: Identifiable, Equatable, Hashable {
    let id: String
    var name: String
    var count: Int
}

struct Genre: Identifiable, Equatable, Hashable {
    let id: String
    var name: String
}

struct Profile: Identifiable, Equatable {
    let id: String
    var name: String
    var avatar: URL?
}

struct SessionInfo {
    var status: String?
    var authURL: String?
    var guid: String?
    var name: String?
    var base = ""
    var href = ""
    var isMember: Bool { status == "CURRENT_MEMBER" && !(authURL ?? "").isEmpty }
}

func decodeEntities(_ s: String) -> String {
    guard s.contains("&") else { return s }
    var out = s
    for (k, v) in ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&#x27;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "] {
        out = out.replacingOccurrences(of: k, with: v)
    }
    return out
}
