import Foundation

/// MacFlix's log. Every line goes to ~/Library/Logs/MacFlix/MacFlix.log (Console.app opens it
/// too), so the cause of a failure is kept even when the app was opened from Finder, and to
/// stderr for runs from a terminal. Lines look like:
///
///     2026-11-12 18:53:01.456  FAIL  api     episodes of season 80012: Netflix answered HTTP 500
enum Log {
    enum Level: String { case info = "INFO", warn = "WARN", fail = "FAIL" }
    /// Which part of the app wrote the line.
    enum Area: String { case app, api, web }

    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/MacFlix/MacFlix.log")

    private static let queue = DispatchQueue(label: "macflix.log")
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()
    private static var handle: FileHandle? = open()

    static func write(_ message: String, _ level: Level = .info, _ area: Area = .app) {
        let now = Date()
        queue.async {
            let area = area.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0)
            let line = "\(stamp.string(from: now))  \(level.rawValue)  \(area)  \(message)\n"
            handle?.write(Data(line.utf8))
            FileHandle.standardError.write(Data("[macflix] \(line)".utf8))
        }
    }

    /// Opens the file for appending, starting it over once it passes 2 MB (the old one is kept
    /// as MacFlix.previous.log), and marks the start of this run.
    private static func open() -> FileHandle? {
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int, size > 2_000_000 {
            let previous = file.deletingLastPathComponent().appendingPathComponent("MacFlix.previous.log")
            try? fm.removeItem(at: previous)
            try? fm.moveItem(at: file, to: previous)
        }
        if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: file) else { return nil }
        h.seekToEndOfFile()
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let rule = String(repeating: "─", count: 72)
        h.write(Data("\n\(rule)\n  MacFlix \(version) launched \(stamp.string(from: Date()))  ·  macOS \(os)\n\(rule)\n".utf8))
        return h
    }
}
