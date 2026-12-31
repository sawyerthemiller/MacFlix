import SwiftUI

// Things newer than macOS 12, with the nearest it has in their place.

extension View {
    /// `onChange` with the old value and the new.
    @ViewBuilder func onChanged<V: Equatable>(of value: V, _ action: @escaping (_ old: V, _ new: V) -> Void) -> some View {
        if #available(macOS 14.0, *) {
            onChange(of: value) { action($0, $1) }
        } else {
            onChange(of: value) { [value] now in action(value, now) }
        }
    }
    /// Reports a value worked out from this view's place, at first and whenever it changes.
    @ViewBuilder func onGeometryChanged<T: Equatable & Sendable>(for type: T.Type, of value: @escaping @Sendable (GeometryProxy) -> T,
                                                                 action: @escaping (T) -> Void) -> some View {
        if #available(macOS 13.0, *) {
            onGeometryChange(for: type, of: value, action: action)
        } else {
            background(GeometryReader { geo in
                let now = value(geo)
                Color.clear.onAppear { action(now) }.onChange(of: now) { action($0) }
            })
        }
    }

    /// Never shows a scrollbar, even with a mouse plugged in. Before macOS 13 the scroll view's
    /// own `showsIndicators: false` has to do.
    @ViewBuilder func scrollbarNeverShown() -> some View {
        if #available(macOS 13.0, *) { scrollIndicators(.never) } else { self }
    }

    /// Keeps the scrollbar this far from the top and bottom. Before macOS 14 `SoftScrollbar`
    /// does it, through AppKit.
    @ViewBuilder func scrollbarInset(_ inset: CGFloat) -> some View {
        if #available(macOS 14.0, *) { contentMargins(.vertical, inset, for: .scrollIndicators) } else { self }
    }
}

/// Icons macOS 12 doesn't have, which it would leave blank, with a stand-in for each.
enum Symbol {
    static let speed: String = { if #available(macOS 14.0, *) { "gauge.with.needle.fill" } else { "speedometer" } }()
    static let tooManyPeople: String = { if #available(macOS 13.0, *) { "person.2.slash.fill" } else { "person.2.fill" } }()
}

extension String {
    /// What the bracketed parts of a regular expression caught in its first match, or nil if
    /// there's no match. Swift's own `Regex` needs macOS 13.
    func captures(_ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: self).map { String(self[$0]) } ?? "" }
    }
}
