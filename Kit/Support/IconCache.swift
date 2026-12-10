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
    private static let appColorCache = Mutex<[String: NSColor]>([:])

    /// Cached Launch Services bundle lookup to avoid synchronous IPC on every preview render.
    static func applicationURL(forBundleIdentifier bundleID: String) -> URL? {
        if let hit = appURLCache.withLock({ $0[bundleID] }) { return hit }
        let resolved = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        appURLCache.withLock { $0[bundleID] = resolved }
        return resolved
    }

    static func appIcon(forBundleIdentifier bundleID: String, size: CGFloat = displayPixel) -> NSImage? {
        guard let url = applicationURL(forBundleIdentifier: bundleID) else { return nil }
        return icon(forFile: url.path, size: size)
    }

    /// Extracts a vivid yet readable header banner color from an application's icon,
    /// cached per bundle ID. Monochrome icons map to a refined charcoal slate.
    static func accentColor(forBundleIdentifier bundleID: String?) -> NSColor {
        guard let bundleID, !bundleID.isEmpty else {
            return NSColor(srgbRed: 0.36, green: 0.42, blue: 0.50, alpha: 1)
        }
        if let cached = appColorCache.withLock({ $0[bundleID] }) { return cached }
        let color: NSColor
        if let url = applicationURL(forBundleIdentifier: bundleID) {
            let iconImage = icon(forFile: url.path, size: 32)
            color = extractHeaderColor(from: iconImage)
        } else {
            color = NSColor(srgbRed: 0.36, green: 0.42, blue: 0.50, alpha: 1)
        }
        appColorCache.withLock { $0[bundleID] = color }
        return color
    }

    private static func extractHeaderColor(from image: NSImage) -> NSColor {
        let side = 24
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: rep)
        else {
            return NSColor(srgbRed: 0.36, green: 0.42, blue: 0.50, alpha: 1)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .medium
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()

        let bucketCount = 24
        var bucketWeight = [CGFloat](repeating: 0, count: bucketCount)
        var bucketHueSum = [CGFloat](repeating: 0, count: bucketCount)
        var bucketSatSum = [CGFloat](repeating: 0, count: bucketCount)
        var bucketBriSum = [CGFloat](repeating: 0, count: bucketCount)
        var opaquePixels = 0
        var chromaticPixels = 0

        for y in 2..<(side - 2) {
            for x in 2..<(side - 2) {
                guard let pixel = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let a = pixel.alphaComponent
                guard a > 0.5 else { continue }
                opaquePixels += 1
                var h: CGFloat = 0
                var s: CGFloat = 0
                var b: CGFloat = 0
                pixel.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
                // Skip near-white, near-black, and near-gray pixels so brand color surfaces cleanly.
                guard s >= 0.22, b >= 0.18, !(b > 0.94 && s < 0.28) else { continue }
                chromaticPixels += 1
                let idx = min(bucketCount - 1, Int(h * CGFloat(bucketCount)))
                let weight = a * (0.4 + s * 0.6) * (0.5 + b * 0.5)
                bucketWeight[idx] += weight
                bucketHueSum[idx] += h * weight
                bucketSatSum[idx] += s * weight
                bucketBriSum[idx] += b * weight
            }
        }

        guard opaquePixels > 0, chromaticPixels >= max(6, opaquePixels / 14),
            let bestIdx = bucketWeight.indices.max(by: { bucketWeight[$0] < bucketWeight[$1] }),
            bucketWeight[bestIdx] > 0
        else {
            // Neutral monochrome icon (e.g. Terminal / GitHub / Notion) -> refined graphite header
            return NSColor(srgbRed: 0.27, green: 0.29, blue: 0.33, alpha: 1)
        }

        let total = bucketWeight[bestIdx]
        let hue = bucketHueSum[bestIdx] / total
        let rawSat = bucketSatSum[bestIdx] / total
        let rawBri = bucketBriSum[bestIdx] / total

        // Clamp saturation and brightness so white header text always reads crisply.
        // Yellow/lime hues (0.11...0.24) need slightly deeper brightness for white contrast.
        let isLightHue = hue >= 0.11 && hue <= 0.24
        let sat = min(max(rawSat, 0.58), 0.80)
        let bri = isLightHue
            ? min(max(rawBri, 0.64), 0.76)
            : min(max(rawBri, 0.68), 0.86)
        return NSColor(calibratedHue: hue, saturation: sat, brightness: bri, alpha: 1)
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
