import AppKit

/// Quick Look metadata and formatted text live only for the current palette session.
/// Card and Quick Look bitmaps are loaded at their own display sizes.
@MainActor
final class ClipboardPreviewPayload {
    let itemID: ClipboardItem.ID
    let terminalText: TerminalTextLayout?
    let details: Details
    private let copiedAt: Date
    private let imageURL: URL?
    private let imageVersion: UInt64

    struct Details: Sendable {
        var missing = false
        var pixelSize: CGSize?
    }

    private static let cache: NSCache<NSUUID, ClipboardPreviewPayload> = {
        let cache = NSCache<NSUUID, ClipboardPreviewPayload>()
        cache.countLimit = 32
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private static var cacheGeneration: UInt64 = 0

    static func purgeSessionCaches() {
        cacheGeneration &+= 1
        cache.removeAllObjects()
        ImageSearchHighlightPayload.purge()
        ImageThumbnail.purgePreviews()
    }

    private init(
        item: ClipboardItem, terminalText: TerminalTextLayout?, details: Details = Details(),
        imageURL: URL? = nil, imageVersion: UInt64 = 0
    ) {
        self.itemID = item.id
        self.terminalText = terminalText
        self.details = details
        self.copiedAt = item.lastCopiedAt
        self.imageURL = imageURL
        self.imageVersion = imageVersion
    }

    func matches(_ item: ClipboardItem) -> Bool {
        itemID == item.id && copiedAt.timeIntervalSince1970 == item.lastCopiedAt.timeIntervalSince1970
            && imageVersion == (imageURL.map { ImageThumbnail.fileVersion(for: $0) } ?? 0)
    }

    static func cached(for item: ClipboardItem) -> ClipboardPreviewPayload? {
        guard let payload = cache.object(forKey: item.id as NSUUID), payload.matches(item)
        else { return nil }
        return payload
    }

    static func load(
        for item: ClipboardItem, imageURL: URL?, renderMarkdown: Bool
    ) async -> ClipboardPreviewPayload {
        if let hit = cached(for: item) { return hit }
        let generation = cacheGeneration
        let version = imageURL.map { ImageThumbnail.fileVersion(for: $0) } ?? 0
        let (details, layout) = await prepare(item, imageURL: imageURL, renderMarkdown: renderMarkdown)
        let payload = ClipboardPreviewPayload(
            item: item, terminalText: layout, details: details, imageURL: imageURL, imageVersion: version)
        if !Task.isCancelled, generation == cacheGeneration, payload.matches(item) {
            let cost = 1 + (layout?.attributedText.length ?? 0) * MemoryLayout<unichar>.stride
            cache.setObject(payload, forKey: item.id as NSUUID, cost: cost)
        }
        return payload
    }

    @concurrent
    private static func prepare(
        _ item: ClipboardItem, imageURL: URL?, renderMarkdown: Bool
    ) async -> (Details, TerminalTextLayout?) {
        guard !Task.isCancelled else { return (Details(), nil) }
        if item.hasImagePreview {
            guard let imageURL, FileManager.default.fileExists(atPath: imageURL.path) else {
                return (Details(missing: true), nil)
            }
            return (Details(pixelSize: ImageThumbnail.pixelSize(of: imageURL)), nil)
        }
        let layout = terminalLayout(for: item)
        if layout == nil, renderMarkdown, item.kind == .markdown, let text = item.text, !Task.isCancelled {
            MarkdownPreview.prewarm(text)
        }
        return (Details(), layout)
    }

    private nonisolated static func terminalLayout(for item: ClipboardItem) -> TerminalTextLayout? {
        guard let text = item.text, ClipboardTextClassifier.preservesTerminalLayout(for: item, text: text)
        else { return nil }
        return TerminalTextLayout(text)
    }

    /// Quick Look can open before the first card's background formatting finishes.
    static func immediateTextPreview(for item: ClipboardItem) -> ClipboardPreviewPayload {
        cached(for: item) ?? ClipboardPreviewPayload(item: item, terminalText: terminalLayout(for: item))
    }
}
