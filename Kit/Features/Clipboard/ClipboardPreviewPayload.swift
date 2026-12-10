import AppKit

/// A complete preview is published together, so image decoding and metadata cannot resize
/// the pane in separate frames. Cached payloads live only for the current palette session.
@MainActor
final class ClipboardPreviewPayload {
    let itemID: ClipboardItem.ID
    let image: NSImage?
    let terminalText: TerminalTextLayout?
    let details: Details
    private let copiedAt: Date
    private let imageURL: URL?
    private let imageVersion: UInt64

    enum ContentState: Sendable, Equatable {
        case loading, ready, notFound, unavailablePreview
    }

    struct Details: Sendable {
        var contentState: ContentState = .loading
        var characters: Int?
        var words: Int?
        var pixelSize: CGSize?
        var fileBytes: Int?
    }

    private static let cache: NSCache<NSUUID, ClipboardPreviewPayload> = {
        let cache = NSCache<NSUUID, ClipboardPreviewPayload>()
        cache.countLimit = 32
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private static var cacheGeneration: UInt64 = 0

    static func purge() {
        cacheGeneration &+= 1
        cache.removeAllObjects()
    }

    static func purgeSessionCaches() {
        purge()
        ImageSearchHighlightPayload.purge()
        ImageThumbnail.purgePreviews()
    }

    private init(
        item: ClipboardItem, image: NSImage?, terminalText: TerminalTextLayout?, details: Details,
        imageURL: URL?, imageVersion: UInt64
    ) {
        self.itemID = item.id
        self.image = image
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
        for item: ClipboardItem, imageURL: URL?, store: ClipboardStore? = nil
    ) async -> ClipboardPreviewPayload {
        let generation = cacheGeneration
        if let hit = cached(for: item) { return hit }
        let imageVersion = imageURL.map { ImageThumbnail.fileVersion(for: $0) } ?? 0
        let detailsTask = Task.detached(priority: .userInitiated) { () -> (Details, TerminalTextLayout?) in
            var details = Details()
            var terminalText: TerminalTextLayout?
            guard !Task.isCancelled else { return (details, nil) }
            if let text = item.text {
                if ClipboardTextClassifier.preservesTerminalLayout(for: item, text: text) {
                    terminalText = TerminalTextLayout(text)
                } else if item.kind == .markdown {
                    MarkdownPreview.prewarm(text)
                }
                details.characters = text.utf16.count
                var count = 0
                var inWord = false
                for scalar in text.unicodeScalars {
                    guard !Task.isCancelled else { return (details, nil) }
                    let separator = CharacterSet.whitespacesAndNewlines.contains(scalar)
                    if !separator && !inWord { count += 1 }
                    inWord = !separator
                }
                details.words = count
            }
            if let imageURL,
                FileManager.default.fileExists(atPath: imageURL.path)
            {
                details.pixelSize = ImageThumbnail.pixelSize(of: imageURL)
                details.fileBytes = try? URL(fileURLWithPath: imageURL.path)
                    .resourceValues(forKeys: [.fileSizeKey]).fileSize
            }
            return (details, terminalText)
        }
        let payload = await withTaskCancellationHandler {
            let image: NSImage?
            if let imageURL {
                image = await ImageThumbnail.loadAsync(imageURL, maxPixel: 900)
            } else {
                image = nil
            }
            let (loadedDetails, terminalText) = await detailsTask.value
            var details = loadedDetails
            if image != nil {
                details.contentState = .ready
            } else if item.hasImagePreview {
                let exists = imageURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                details.contentState = exists ? .unavailablePreview : .notFound
            } else {
                details.contentState = .ready
            }
            return ClipboardPreviewPayload(
                item: item, image: image, terminalText: terminalText, details: details,
                imageURL: imageURL, imageVersion: imageVersion)
        } onCancel: {
            detailsTask.cancel()
        }
        if !Task.isCancelled, generation == cacheGeneration, payload.matches(item) {
            let cost = (payload.image.map { Int($0.size.width * $0.size.height) * 4 } ?? 1)
                + (payload.terminalText?.attributedText.length ?? 0) * MemoryLayout<unichar>.stride
            cache.setObject(payload, forKey: item.id as NSUUID, cost: cost)
        }
        return payload
    }
}
