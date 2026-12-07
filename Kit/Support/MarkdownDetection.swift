import Markdown

/// Decides whether clipboard text contains Markdown structure. Rendering stays in
/// `MarkdownAttributedRenderer`. Classification must not depend on AppKit text layout.
enum MarkdownDetection {
    private static let maximumRenderedBytes = 512 * 1024

    nonisolated static func isMarkdown(_ source: String) -> Bool {
        document(for: source) != nil
    }

    nonisolated static func document(for source: String) -> Document? {
        guard source.utf8.count <= maximumRenderedBytes, mayContainMarkup(source) else { return nil }
        let document = Document(parsing: source, options: [.disableSmartOpts])
        return containsVisibleMarkup(document) ? document : nil
    }

    /// Single-pass UTF-8 pre-check that rejects plain paragraphs before invoking cmark-gfm.
    private nonisolated static func mayContainMarkup(_ source: String) -> Bool {
        var lineStart = true
        var leadingSpaces = 0
        var trailingSpaces = 0
        var sawDigitAtLineStart = false
        var prev1: UInt8 = 0
        var prev2: UInt8 = 0
        var prev3: UInt8 = 0

        for b in source.utf8 {
            if b == 0x0A {
                if trailingSpaces >= 2 { return true }
                lineStart = true; leadingSpaces = 0; trailingSpaces = 0; sawDigitAtLineStart = false
                prev3 = prev2; prev2 = prev1; prev1 = b
                continue
            }
            if b == 0x0D { continue }

            if lineStart {
                if b == 0x20 {
                    leadingSpaces += 1
                    if leadingSpaces >= 4 { return true }
                    trailingSpaces += 1
                    prev3 = prev2; prev2 = prev1; prev1 = b
                    continue
                }
                if b == 0x09 { return true }
                if b >= 48 && b <= 57 {
                    sawDigitAtLineStart = true
                    prev3 = prev2; prev2 = prev1; prev1 = b
                    continue
                }
                if sawDigitAtLineStart && (b == 0x2E || b == 0x29) { return true }
                lineStart = false
                sawDigitAtLineStart = false
            }

            trailingSpaces = (b == 0x20) ? (trailingSpaces + 1) : 0

            switch b {
            case 0x23, 0x2A, 0x5F, 0x60, 0x5B, 0x3E, 0x7E, 0x7C,
                 0x3C, 0x2D, 0x2B, 0x3D, 0x21, 0x5C, 0x40:
                // # * _ ` [ > ~ | < - + = ! \ @
                return true
            case 0x2F where prev1 == 0x2F && prev2 == 0x3A:
                return true // ://
            case 0x2E where prev1 == 0x77 && prev2 == 0x77 && prev3 == 0x77:
                return true // www.
            default:
                break
            }
            prev3 = prev2; prev2 = prev1; prev1 = b
        }
        return false
    }

    private nonisolated static func containsVisibleMarkup(_ markup: any Markup) -> Bool {
        switch markup {
        case is Document, is Paragraph:
            return markup.children.contains { containsVisibleMarkup($0) }
        case is Markdown.Text, is SoftBreak:
            return false
        default:
            return true
        }
    }
}
