import AppKit
import Synchronization

enum IconCache {
    private final class Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private static let displayPixel: CGFloat = 48
    private static let cache: Box<NSCache<NSString, NSImage>> = {
        let c = NSCache<NSString, NSImage>()
        c.totalCostLimit = 32 * 1024 * 1024
        return Box(c)
    }()
    private static let appURLCache = Mutex<[String: URL?]>([:])

    /// Cached Launch Services bundle lookup to avoid synchronous IPC on every preview render.
    static func applicationURL(forBundleIdentifier bundleID: String) -> URL? {
        if let hit = appURLCache.withLock({ $0[bundleID] }) { return hit }
        let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        appURLCache.withLock { $0[bundleID] = resolved }
        return resolved
    }

    private static func key(for path: String, version: UInt64, size: CGFloat) -> NSString {
        "\(path)#\(version)#\(size)" as NSString
    }

    static func cached(forFile path: String, version: UInt64 = 0, size: CGFloat = displayPixel) -> NSImage? {
        cache.value.object(forKey: key(for: path, version: version, size: size))
    }

    static func loadAsync(forFile path: String, version: UInt64 = 0, size: CGFloat = displayPixel) async -> NSImage? {
        if let cached = cached(forFile: path, version: version, size: size) { return cached }
        let task = Task.detached(priority: .userInitiated) { () -> Box<NSImage?> in
            guard !Task.isCancelled, FileManager.default.fileExists(atPath: path) else { return Box(nil) }
            return Box(icon(forFile: path, version: version, size: size))
        }
        let decoded = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        return Task.isCancelled ? nil : decoded.value
    }

    static func icon(forFile path: String, version: UInt64 = 0, size: CGFloat = displayPixel) -> NSImage {
        let key = key(for: path, version: version, size: size)
        if let cached = cache.value.object(forKey: key) { return cached }
        let (icon, cost) = downsampled(NSWorkspace.shared.icon(forFile: path), size: size)
        cache.value.setObject(icon, forKey: key, cost: cost)
        return icon
    }

    private static func downsampled(_ source: NSImage, size: CGFloat) -> (NSImage, Int) {
        let pixels = Int(size * 2)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)
        else { return (source, Int(size * size * 4)) }
        rep.size = NSSize(width: size, height: size)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            return (source, Int(size * size * 4))
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(in: NSRect(origin: .zero, size: rep.size))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return (image, rep.bytesPerRow * rep.pixelsHigh)
    }
}
