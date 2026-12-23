import Foundation

/// A Falcor "JSON Graph" as returned by Netflix's pathEvaluator endpoint.
/// Handles `ref` hops and `atom` unwrapping so callers can just ask for a path.
struct JSONGraph {
    var root: [String: Any] = [:]

    var isEmpty: Bool { root.isEmpty }

    static func key(_ any: Any) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return "\(any)"
    }

    static func refTarget(_ any: Any?) -> [String]? {
        guard let d = any as? [String: Any], (d["$type"] as? String) == "ref",
              let v = d["value"] as? [Any] else { return nil }
        return v.map(key)
    }

    static func unwrap(_ any: Any?) -> Any? {
        guard let any, !(any is NSNull) else { return nil }
        if let d = any as? [String: Any], let t = d["$type"] as? String {
            guard t == "atom", let v = d["value"], !(v is NSNull) else { return nil }
            return v
        }
        return any
    }

    private func walk(_ path: [String], hops: Int = 0) -> Any? {
        guard hops < 16 else { return nil }
        var current: Any = root
        for (i, k) in path.enumerated() {
            guard let dict = current as? [String: Any], let next = dict[k] else { return nil }
            if let target = Self.refTarget(next) {
                return walk(target + Array(path[(i + 1)...]), hops: hops + 1)
            }
            if i < path.count - 1, let d = next as? [String: Any], (d["$type"] as? String) == "atom",
               let inner = d["value"] {
                current = inner
            } else {
                current = next
            }
        }
        return current
    }

    /// The path a (possibly ref-containing) path finally lands on.
    func canonical(_ path: [String]) -> [String]? {
        var p = path
        var hops = 0
        outer: while hops < 16 {
            var current: Any = root
            for (i, k) in p.enumerated() {
                guard let dict = current as? [String: Any], let next = dict[k] else {
                    return hops > 0 ? p : nil
                }
                if let target = Self.refTarget(next) {
                    p = target + Array(p[(i + 1)...])
                    hops += 1
                    continue outer
                }
                current = next
            }
            return p
        }
        return nil
    }

    func value(_ path: [String]) -> Any? { Self.unwrap(walk(path)) }
    func dict(_ path: [String]) -> [String: Any]? { value(path) as? [String: Any] }
    func string(_ path: [String]) -> String? {
        guard let v = value(path) else { return nil }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }
    func int(_ path: [String]) -> Int? { Self.int(value(path)) }

    static func int(_ any: Any?) -> Int? {
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    static func merge(_ a: [String: Any], _ b: [String: Any]) -> [String: Any] {
        var out = a
        for (k, v) in b {
            if let av = out[k] as? [String: Any], av["$type"] == nil {
                if let bv = v as? [String: Any] {
                    // Never let an empty materialized atom wipe out a real branch.
                    if bv["$type"] == nil { out[k] = merge(av, bv) }
                }
            } else {
                out[k] = v
            }
        }
        return out
    }
}
