import AppKit
import SwiftUI

private enum MarkdownPreviewCache {
    final class Entry {
        let markdown: NSAttributedString?
        init(_ markdown: NSAttributedString?) { self.markdown = markdown }
    }

    final class Store: @unchecked Sendable {
        let values: NSCache<NSString, Entry> = {
            let c = NSCache<NSString, Entry>()
            c.totalCostLimit = 16 * 1024 * 1024
            return c
        }()
    }

    static let shared = Store()

    static func key(source: String, fontSize: CGFloat?) -> NSString {
        "\(fontSize.map { Int(($0 * 10).rounded()) } ?? -1)|\(source)" as NSString
    }
}

/// GitHub-flavored Markdown preview for stored Markdown items.
struct MarkdownPreview: View, Equatable {
    let source: String
    var query: String = ""
    var fontSize: CGFloat? = nil

    nonisolated static func prewarm(_ source: String, fontSize: CGFloat? = nil) {
        _ = render(source, fontSize: fontSize)
    }

    private nonisolated static func render(_ source: String, fontSize: CGFloat?) -> NSAttributedString? {
        let key = MarkdownPreviewCache.key(source: source, fontSize: fontSize)
        if let cached = MarkdownPreviewCache.shared.values.object(forKey: key) {
            return cached.markdown
        }
        let markdown = MarkdownAttributedRenderer.render(source, basePointSize: fontSize)
        MarkdownPreviewCache.shared.values.setObject(
            MarkdownPreviewCache.Entry(markdown), forKey: key,
            cost: max(source.utf8.count, markdown?.length ?? 0))
        return markdown
    }

    var body: some View {
        let attributed: NSAttributedString
        if let markdown = Self.render(source, fontSize: fontSize) {
            attributed = SearchHighlight.applying(to: markdown, query: query)
        } else {
            let size = fontSize ?? NSFont.preferredFont(forTextStyle: .subheadline).pointSize
            attributed = SearchHighlight.nsAttributed(
                source, query: query, font: ClipboardPreviewFont.regular(ofSize: size))
        }
        return AttributedTextPreview(
            nsAttributed: attributed,
            contentID: PreviewContentID(source: source, query: query),
            fontSize: fontSize)
    }
}
