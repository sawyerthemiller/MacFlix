import AppKit
import CryptoKit

/// Every picture the app shows (cards, banners, logos, episode stills, profile pictures) comes
/// through here. A picture is kept two ways: decoded in memory for this run, and as downloaded
/// in ~/Library/Caches/MacFlix/Images, so later launches read it from disk instead of the network.
enum ImageStore {
    static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MacFlix/Images", isDirectory: true)

    /// The disk cache is trimmed back under this at launch, oldest pictures first.
    private static let diskLimit = 1_000_000_000

    private static let memory: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.totalCostLimit = 384 * 1024 * 1024
        return c
    }()

    /// The disk cache is the only cache: URLSession's own would store everything a second time.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    /// A picture's name on disk. Netflix serves the same picture from several hosts, so the
    /// host is left out and only the path identifies it.
    private static func name(_ url: URL) -> String {
        let id = url.path + "?" + (url.query ?? "")
        return SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func key(_ url: URL, _ maxPixel: Int) -> NSString { "\(maxPixel)|\(name(url))" as NSString }

    /// The decoded picture, if this run has already loaded it.
    static func inMemory(_ url: URL, maxPixel: Int) -> NSImage? { memory.object(forKey: key(url, maxPixel)) }

    /// Reads the picture from disk, or downloads and saves it, then decodes it no larger than
    /// `maxPixel` on its longest side. All off the main thread, so scrolling never waits on it.
    @MainActor static func load(_ url: URL, maxPixel: Int) async -> NSImage? {
        let key = key(url, maxPixel), file = folder.appendingPathComponent(name(url))
        let decoded = await Task.detached(priority: .userInitiated) { () -> Decoded? in
            var data = try? Data(contentsOf: file)
            if data == nil, let (fresh, response) = try? await session.data(from: url),
               (response as? HTTPURLResponse)?.statusCode ?? 200 == 200 {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? fresh.write(to: file, options: .atomic)
                data = fresh
            }
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceShouldCacheImmediately: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: maxPixel]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                try? FileManager.default.removeItem(at: file)   // not a picture: don't keep it
                return nil
            }
            return Decoded(image: NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
        }.value
        guard let image = decoded?.image else { return nil }
        memory.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height) * 4)
        return image
    }

    private struct Decoded: @unchecked Sendable { let image: NSImage }

    private static func files() -> [(url: URL, size: Int, date: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), let size = v.fileSize else { return nil }
            return (url, size, v.contentModificationDate ?? .distantPast)
        }
    }

    /// How much disk the saved pictures take, in bytes.
    static func diskSize() async -> Int {
        await Task.detached(priority: .utility) { files().reduce(0) { $0 + $1.size } }.value
    }

    /// A size in whole numbers, like "412 MB": no decimals.
    static func sizeLabel(_ bytes: Int) -> String {
        var value = Double(bytes), unit = 0
        let units = ["bytes", "KB", "MB", "GB"]
        while value >= 1000, unit < units.count - 1 { value /= 1000; unit += 1 }
        return "\(Int(value.rounded())) \(units[unit])"
    }

    /// Deletes every saved picture.
    static func clear() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Run once at launch: if the saved pictures have grown past the limit, the oldest go
    /// until a fifth of the limit is free again.
    static func trim() {
        Task.detached(priority: .utility) {
            var all = files().sorted { $0.date < $1.date }
            var total = all.reduce(0) { $0 + $1.size }
            guard total > diskLimit else { return }
            while total > diskLimit * 4 / 5, !all.isEmpty {
                let oldest = all.removeFirst()
                try? FileManager.default.removeItem(at: oldest.url)
                total -= oldest.size
            }
        }
    }
}
