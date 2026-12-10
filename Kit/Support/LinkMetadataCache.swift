import AppKit
import CryptoKit
import Foundation
import ImageIO

/// Cached rich metadata fetched asynchronously for clipboard link cards (webpage title,
/// OpenGraph/Twitter hero banner image, and website favicon/apple-touch-icon).
final class LinkPreviewMetadata: @unchecked Sendable {
    let title: String?
    let heroImage: NSImage?
    let favicon: NSImage?

    init(title: String?, heroImage: NSImage?, favicon: NSImage?) {
        self.title = title
        self.heroImage = heroImage
        self.favicon = favicon
    }

    var hasContent: Bool {
        (title?.isEmpty == false) || heroImage != nil || favicon != nil
    }
}

/// Asynchronous, memory- and disk-cached webpage metadata fetcher for clipboard link cards.
/// Deduplicates concurrent requests per URL, skips localhost/LAN targets, enforces tight
/// timeouts and payload limits, and persists results under `~/Library/Caches/com.eli.Kit/link-previews`.
enum LinkMetadataCache {
    private final class Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private struct DiskRecord: Codable {
        let title: String?
        let fetchedAt: Date
        let hasHero: Bool
        let hasFavicon: Bool
    }

    private actor Coordinator {
        private var inFlight: [String: Task<LinkPreviewMetadata?, Never>] = [:]
        private var failedAt: [String: Date] = [:]
        private let failureCooldown: TimeInterval = 10 * 60

        func fetch(rawURL: String) async -> LinkPreviewMetadata? {
            let key = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = LinkMetadataCache.fetchableURL(from: key) else { return nil }

            if let cached = LinkMetadataCache.cached(for: key) {
                return cached
            }

            if let failed = failedAt[key], Date().timeIntervalSince(failed) < failureCooldown {
                return nil
            }

            if let existing = inFlight[key] {
                return await existing.value
            }

            let task = Task.detached(priority: .utility) { () -> LinkPreviewMetadata? in
                if let disk = LinkMetadataCache.loadFromDisk(for: key) {
                    LinkMetadataCache.storeInMemory(disk, for: key)
                    return disk
                }
                let fetched = await LinkMetadataCache.fetchOverNetwork(url: url)
                if let fetched, fetched.hasContent {
                    LinkMetadataCache.storeInMemory(fetched, for: key)
                    LinkMetadataCache.saveToDisk(fetched, for: key)
                    return fetched
                }
                return nil
            }

            inFlight[key] = task
            let result = await task.value
            inFlight[key] = nil
            if result == nil {
                failedAt[key] = Date()
            } else {
                failedAt[key] = nil
            }
            return result
        }
    }

    private static let memoryCache: Box<NSCache<NSString, LinkPreviewMetadata>> = {
        let cache = NSCache<NSString, LinkPreviewMetadata>()
        cache.countLimit = 256
        return Box(cache)
    }()

    private static let coordinator = Coordinator()

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4.5
        config.timeoutIntervalForResource = 7.0
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 4
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            "Accept": "text/html,application/xhtml+xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
        ]
        return URLSession(configuration: config)
    }()

    private static let cacheDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("com.eli.Kit", isDirectory: true)
            .appendingPathComponent("link-previews", isDirectory: true)
    }()

    private static let diskTTL: TimeInterval = 7 * 24 * 60 * 60

    static func cached(for rawURL: String) -> LinkPreviewMetadata? {
        let key = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        return memoryCache.value.object(forKey: key as NSString)
    }

    static func load(for rawURL: String) async -> LinkPreviewMetadata? {
        await coordinator.fetch(rawURL: rawURL)
    }

    private static func storeInMemory(_ metadata: LinkPreviewMetadata, for key: String) {
        memoryCache.value.setObject(metadata, forKey: key as NSString)
    }

    // MARK: - URL Filtering

    private static func fetchableURL(from raw: String) -> URL? {
        guard let url = URL(string: raw),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = url.host?.lowercased(), !host.isEmpty
        else { return nil }

        // Skip loopback, link-local, and private LAN hosts so dev URLs never stall.
        if host == "localhost"
            || host == "::1"
            || host == "0.0.0.0"
            || host.hasSuffix(".local")
            || host.hasPrefix("127.")
            || host.hasPrefix("10.")
            || host.hasPrefix("192.168.")
            || host.hasPrefix("169.254.")
        {
            return nil
        }
        return url
    }

    // MARK: - Disk Persistence

    private static func entryDirectory(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent(hex, isDirectory: true)
    }

    private static func loadFromDisk(for key: String) -> LinkPreviewMetadata? {
        let dir = entryDirectory(for: key)
        let metaURL = dir.appendingPathComponent("meta.json")
        guard let data = try? Data(contentsOf: metaURL),
            let record = try? JSONDecoder().decode(DiskRecord.self, from: data),
            Date().timeIntervalSince(record.fetchedAt) < diskTTL
        else { return nil }

        let hero = record.hasHero ? NSImage(contentsOf: dir.appendingPathComponent("hero.png")) : nil
        let favicon = record.hasFavicon ? NSImage(contentsOf: dir.appendingPathComponent("favicon.png")) : nil
        let metadata = LinkPreviewMetadata(title: record.title, heroImage: hero, favicon: favicon)
        return metadata.hasContent ? metadata : nil
    }

    private static func saveToDisk(_ metadata: LinkPreviewMetadata, for key: String) {
        let dir = entryDirectory(for: key)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var savedHero = false
        if let hero = metadata.heroImage, let png = pngData(from: hero) {
            try? png.write(to: dir.appendingPathComponent("hero.png"), options: .atomic)
            savedHero = true
        }
        var savedFavicon = false
        if let icon = metadata.favicon, let png = pngData(from: icon) {
            try? png.write(to: dir.appendingPathComponent("favicon.png"), options: .atomic)
            savedFavicon = true
        }
        let record = DiskRecord(
            title: metadata.title, fetchedAt: Date(), hasHero: savedHero, hasFavicon: savedFavicon)
        if let encoded = try? JSONEncoder().encode(record) {
            try? encoded.write(to: dir.appendingPathComponent("meta.json"), options: .atomic)
        }
    }

    private static func pngData(from image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    // MARK: - Network Fetch & HTML Parsing

    private static func fetchOverNetwork(url: URL) async -> LinkPreviewMetadata? {
        var title: String?
        var ogImageURL: URL?
        var iconURLs: [URL] = []
        var baseURL = url

        // 1. Fetch HTML head (capped at 256 KB)
        if let (data, response) = try? await fetchLimited(url: url, maxBytes: 256 * 1024),
            let http = response as? HTTPURLResponse,
            (200..<400).contains(http.statusCode)
        {
            baseURL = http.url ?? url
            let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if contentType.isEmpty || contentType.contains("html") || contentType.contains("xml") {
                if let html = decodeHTML(data) {
                    let parsed = parseHTMLHead(html, baseURL: baseURL)
                    title = parsed.title
                    ogImageURL = parsed.ogImageURL
                    iconURLs = parsed.iconURLs
                }
            }
        }

        // Always try standard root /favicon.ico as fallback icon candidate
        if let rootFavicon = URL(string: "/favicon.ico", relativeTo: baseURL)?.absoluteURL,
            !iconURLs.contains(rootFavicon)
        {
            iconURLs.append(rootFavicon)
        }

        // 2. Fetch og:image & website favicon concurrently
        async let fetchedHero: (NSImage, CGSize)? = {
            guard let ogImageURL else { return nil }
            return await fetchImage(url: ogImageURL, maxBytes: 2 * 1024 * 1024, maxPixelSize: 480)
        }()

        async let fetchedIcon: NSImage? = {
            for candidate in iconURLs.prefix(3) {
                if let (img, _) = await fetchImage(url: candidate, maxBytes: 512 * 1024, maxPixelSize: 96) {
                    return img
                }
            }
            return nil
        }()

        let heroPair = await fetchedHero
        var finalHero: NSImage?
        var finalFavicon = await fetchedIcon

        if let (img, pixelSize) = heroPair {
            // Small square og:images (e.g. site logos <= 96px) belong in the icon tile, not stretched full-bleed.
            if pixelSize.width >= 140 && pixelSize.height >= 80 {
                finalHero = img
            } else if finalFavicon == nil {
                finalFavicon = img
            }
        }

        return LinkPreviewMetadata(title: title, heroImage: finalHero, favicon: finalFavicon)
    }

    private static func fetchLimited(url: URL, maxBytes: Int) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 4.5
        let (bytes, response) = try await session.bytes(for: request)
        var buffer = Data()
        buffer.reserveCapacity(min(maxBytes, 32 * 1024))
        for try await chunk in bytes {
            buffer.append(chunk)
            if buffer.count >= maxBytes { break }
        }
        return (buffer, response)
    }

    private static func fetchImage(
        url: URL, maxBytes: Int, maxPixelSize: Int
    ) async -> (NSImage, CGSize)? {
        guard let (data, response) = try? await fetchLimited(url: url, maxBytes: maxBytes),
            let http = response as? HTTPURLResponse,
            (200..<300).contains(http.statusCode),
            !data.isEmpty
        else { return nil }

        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any]
        let rawW = (props?[kCGImagePropertyPixelWidth] as? CGFloat) ?? 0
        let rawH = (props?[kCGImagePropertyPixelHeight] as? CGFloat) ?? 0

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        let size = NSSize(width: cg.width, height: cg.height)
        let image = NSImage(cgImage: cg, size: size)
        let pixelSize = CGSize(
            width: rawW > 0 ? rawW : CGFloat(cg.width),
            height: rawH > 0 ? rawH : CGFloat(cg.height))
        return (image, pixelSize)
    }

    private static func decodeHTML(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let gb = String(data: data, encoding: gb18030) { return gb }
        return String(data: data, encoding: .isoLatin1)
    }

    private struct ParsedHead {
        var title: String?
        var ogImageURL: URL?
        var iconURLs: [URL] = []
    }

    private static func parseHTMLHead(_ html: String, baseURL: URL) -> ParsedHead {
        // Narrow to <head> if present for speed; fall back to first 48 KB of document.
        let slice: String
        if let headEnd = html.range(of: "</head>", options: .caseInsensitive) {
            slice = String(html[..<headEnd.upperBound])
        } else {
            slice = String(html.prefix(48_000))
        }

        var ogTitle: String?
        var twitterTitle: String?
        var ogImage: String?
        var twitterImage: String?
        var appleIcons: [URL] = []
        var standardIcons: [URL] = []

        // Parse <meta ...> tags
        if let metaRegex = try? NSRegularExpression(pattern: "<meta\\b[^>]*>", options: [.caseInsensitive]) {
            let ns = slice as NSString
            let range = NSRange(location: 0, length: ns.length)
            for match in metaRegex.matches(in: slice, range: range) {
                let tag = ns.substring(with: match.range)
                let attrs = extractAttributes(from: tag)
                let key = (attrs["property"] ?? attrs["name"] ?? "").lowercased()
                guard let content = attrs["content"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !content.isEmpty
                else { continue }
                switch key {
                case "og:title": ogTitle = ogTitle ?? decodeEntities(content)
                case "twitter:title": twitterTitle = twitterTitle ?? decodeEntities(content)
                case "og:image", "og:image:secure_url": ogImage = ogImage ?? decodeEntities(content)
                case "twitter:image", "twitter:image:src": twitterImage = twitterImage ?? decodeEntities(content)
                default: break
                }
            }
        }

        // Parse <title>...</title>
        var docTitle: String?
        if let titleRegex = try? NSRegularExpression(
            pattern: "<title\\b[^>]*>([\\s\\S]*?)</title>", options: [.caseInsensitive]),
            let match = titleRegex.firstMatch(in: slice, range: NSRange(location: 0, length: (slice as NSString).length)),
            match.numberOfRanges > 1
        {
            let raw = (slice as NSString).substring(with: match.range(at: 1))
            let cleaned = decodeEntities(raw)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { docTitle = cleaned }
        }

        // Parse <link rel="...icon..." href="...">
        if let linkRegex = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]) {
            let ns = slice as NSString
            let range = NSRange(location: 0, length: ns.length)
            for match in linkRegex.matches(in: slice, range: range) {
                let tag = ns.substring(with: match.range)
                let attrs = extractAttributes(from: tag)
                guard let rel = attrs["rel"]?.lowercased(),
                    rel.contains("icon"),
                    let href = attrs["href"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !href.isEmpty,
                    !href.hasPrefix("data:"),
                    !href.lowercased().hasSuffix(".svg"),
                    let resolved = resolveURL(decodeEntities(href), base: baseURL)
                else { continue }
                if rel.contains("apple-touch-icon") {
                    appleIcons.append(resolved)
                } else {
                    standardIcons.append(resolved)
                }
            }
        }

        let resolvedTitle = [ogTitle, twitterTitle, docTitle]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let resolvedImage = [ogImage, twitterImage]
            .compactMap { $0.flatMap { resolveURL($0, base: baseURL) } }
            .first

        return ParsedHead(
            title: resolvedTitle,
            ogImageURL: resolvedImage,
            iconURLs: appleIcons + standardIcons)
    }

    private static func resolveURL(_ raw: String, base: URL) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//"), let scheme = base.scheme {
            return URL(string: "\(scheme):\(trimmed)")
        }
        return URL(string: trimmed, relativeTo: base)?.absoluteURL
    }

    private static func extractAttributes(from tag: String) -> [String: String] {
        var result: [String: String] = [:]
        guard let regex = try? NSRegularExpression(
            pattern: "([a-zA-Z0-9_:-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))",
            options: [])
        else { return result }
        let ns = tag as NSString
        for match in regex.matches(in: tag, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: match.range(at: 1)).lowercased()
            let valueRange = match.range(at: 2).location != NSNotFound ? match.range(at: 2)
                : (match.range(at: 3).location != NSNotFound ? match.range(at: 3) : match.range(at: 4))
            if valueRange.location != NSNotFound {
                result[name] = ns.substring(with: valueRange)
            }
        }
        return result
    }

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        if out.contains("&#"),
            let regex = try? NSRegularExpression(pattern: "&#(x?[0-9a-fA-F]+);")
        {
            let ns = out as NSString
            let matches = regex.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed()
            for match in matches {
                let codeStr = ns.substring(with: match.range(at: 1))
                let value: UInt32? = codeStr.lowercased().hasPrefix("x")
                    ? UInt32(codeStr.dropFirst(), radix: 16)
                    : UInt32(codeStr, radix: 10)
                if let value, let scalar = UnicodeScalar(value) {
                    out = (out as NSString).replacingCharacters(in: match.range, with: String(scalar))
                }
            }
        }
        return out
    }
}
