import AppKit
import Markdown

/// Converts a GitHub-flavored Markdown syntax tree into fully styled AppKit text.
enum MarkdownAttributedRenderer {
    private static let references = try! NSRegularExpression(pattern: #"""
        (?x)
        (?<![A-Za-z0-9_./@+-])
        (?:
            https?://[^\s<>“”"'，、。；（）()\[\]]*[A-Za-z0-9_/\x23%~=+-]
          | (?:~/|\.{1,2}/|/(?=[A-Za-z0-9_*])|[A-Za-z0-9_.*@+-]+/)
            (?:[A-Za-z0-9_.*@/+~-]*[A-Za-z0-9_*/@+~-])?(?::[0-9]+(?:-[0-9]+)?)?
          | [A-Za-z0-9_*-]+(?:\.[A-Za-z0-9_*-]+)*\.[A-Za-z]{2,}(?::[0-9]+(?:-[0-9]+)?)?
          | (?:[0-9]{1,3}\.){3}[0-9]{1,3}(?::[0-9]+)?
          | :[0-9]{2,5}
        )
        (?![A-Za-z0-9_/@+-])
        """#)
    private static let terminalHeadings = try! NSRegularExpression(pattern:
        #"(?m)^[\t ]*(?:#{1,6}[\t ]+|[一二三四五六七八九十]+、)\S[^\r\n]*"#)
    private static let terminalDividers = try! NSRegularExpression(pattern:
        #"(?m)^[\t ]*[─━═]{3,}[\t ]*$"#)
    private static let inlineBreak = try! NSRegularExpression(
        pattern: #"^<br\s*/?>$"#, options: .caseInsensitive)

    nonisolated static func render(
        _ source: String,
        basePointSize: CGFloat? = nil
    ) -> NSAttributedString? {
        guard let document = MarkdownDetection.document(for: source) else { return nil }
        var renderer = Renderer(
            basePointSize: basePointSize
                ?? NSFont.preferredFont(forTextStyle: .subheadline).pointSize)
        renderer.renderDocument(document)
        NerdSymbolsFont.applyFallback(
            to: renderer.output,
            baseFont: NSFont.systemFont(ofSize: renderer.basePointSize))
        return renderer.output
    }

    // Keep terminal ranges in the original string so the fixed-width layout is unchanged
    static func colorTerminalText(_ target: NSMutableAttributedString) {
        let source = target.string
        guard source.utf8.count <= CodeSyntaxHighlighter.maximumHighlightedBytes else { return }
        let range = NSRange(location: 0, length: target.length)
        target.beginEditing()
        defer { target.endEditing() }
        for match in terminalHeadings.matches(in: source, range: range) {
            target.addAttribute(.foregroundColor, value: NSColor.systemPurple, range: match.range)
        }
        for match in terminalDividers.matches(in: source, range: range) {
            target.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: match.range)
        }
        colorReferences(in: source, at: 0, of: target)
    }

    private static func colorReferences(
        in source: String, at offset: Int, of target: NSMutableAttributedString
    ) {
        // Every branch of `references` requires `.`, `/`, or `:`
        guard source.utf8.contains(where: { $0 == 0x2E || $0 == 0x2F || $0 == 0x3A }) else { return }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        for match in references.matches(in: source, range: range) {
            target.addAttribute(
                .foregroundColor, value: NSColor.systemBlue,
                range: NSRange(location: offset + match.range.location, length: match.range.length))
        }
    }

    private struct InlineStyle: OptionSet, Hashable, Sendable {
        let rawValue: UInt8
        static let strong = InlineStyle(rawValue: 1 << 0)
        static let emphasis = InlineStyle(rawValue: 1 << 1)
        static let code = InlineStyle(rawValue: 1 << 2)
        static let strikethrough = InlineStyle(rawValue: 1 << 3)
    }

    private struct FontKey: Hashable {
        let style: UInt8
        let sizeTenths: Int
    }

    private struct StyleKey: Hashable {
        let leftIndent: Int
        let spacingAfter: Int
        let hangingIndent: Int
    }

    private struct Renderer {
        let output = NSMutableAttributedString(string: "")
        let basePointSize: CGFloat
        private let listStep: CGFloat = 18
        private let inlineCodeBg = NSColor.labelColor.withAlphaComponent(0.08)
        private var fontCache: [FontKey: NSFont] = [:]
        private var styleCache: [StyleKey: NSParagraphStyle] = [:]

        init(basePointSize: CGFloat) {
            self.basePointSize = basePointSize
        }

        mutating func renderDocument(_ document: Document) {
            output.beginEditing()
            defer { output.endEditing() }
            for child in document.children {
                renderBlock(child, leftIndent: 0)
            }
        }

        private mutating func renderBlock(_ block: any Markup, leftIndent: CGFloat) {
            switch block {
            case let paragraph as Paragraph:
                commit(inlineContent(of: paragraph),
                       paragraphStyle: cachedBodyStyle(leftIndent: leftIndent, spacingAfter: 8))
            case let heading as Heading:
                let inc: CGFloat = switch heading.level {
                case 1: 3
                case 2: 2
                case 3: 1.5
                default: 0.5
                }
                let content = inlineContent(
                    of: heading, inheritedStyle: .strong, pointSize: basePointSize + inc)
                let style = makeBodyStyle(leftIndent: leftIndent, spacingAfter: 5)
                style.paragraphSpacingBefore = heading.level <= 2 ? 10 : 7
                commit(content, paragraphStyle: style)
            case let list as OrderedList:
                for (offset, item) in list.listItems.enumerated() {
                    appendListItem(item, marker: "\(Int(list.startIndex) + offset).", leftIndent: leftIndent)
                }
            case let list as UnorderedList:
                for item in list.listItems {
                    let marker = switch item.checkbox {
                    case .some(.checked): "☑︎"
                    case .some(.unchecked): "☐"
                    case nil: "•"
                    }
                    appendListItem(item, marker: marker, leftIndent: leftIndent)
                }
            case let quote as BlockQuote:
                for child in quote.children {
                    if let paragraph = child as? Paragraph {
                        let content = NSMutableAttributedString(string: "")
                        append("▎\t", to: content, color: .tertiaryLabelColor)
                        appendInlineChildren(of: paragraph, to: content)
                        let style = makeBodyStyle(
                            leftIndent: leftIndent, spacingAfter: 6, hangingIndent: leftIndent + 16)
                        style.tabStops = [NSTextTab(textAlignment: .left, location: leftIndent + 16)]
                        commit(content, paragraphStyle: style)
                    } else {
                        renderBlock(child, leftIndent: leftIndent + 16)
                    }
                }
            case let code as CodeBlock:
                let content = CodeSyntaxHighlighter.highlight(
                    code.code.trimmingCharacters(in: .newlines),
                    attributes: [
                        .font: font(for: .code, pointSize: basePointSize - 0.5),
                        .foregroundColor: NSColor.labelColor,
                    ])
                let style = makeBodyStyle(
                    leftIndent: leftIndent + 8, spacingAfter: 8, hangingIndent: leftIndent + 8)
                style.paragraphSpacingBefore = 3
                commit(content, paragraphStyle: style)
            case is ThematicBreak:
                let content = NSMutableAttributedString(
                    string: "━━━━━━━━━━━━━━━━",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 8, weight: .regular),
                        .foregroundColor: NSColor.separatorColor,
                    ])
                let style = makeBodyStyle(leftIndent: leftIndent, spacingAfter: 7)
                style.paragraphSpacingBefore = 4
                commit(content, paragraphStyle: style)
            case let table as Table:
                appendTable(table, leftIndent: leftIndent)
            case let html as HTMLBlock:
                let content = NSMutableAttributedString(
                    string: html.rawHTML,
                    attributes: [.font: font(for: .code), .foregroundColor: NSColor.secondaryLabelColor])
                commit(content, paragraphStyle: cachedBodyStyle(leftIndent: leftIndent, spacingAfter: 8))
            default:
                for child in block.children { renderBlock(child, leftIndent: leftIndent) }
            }
        }

        private mutating func appendListItem(
            _ item: ListItem, marker: String, leftIndent: CGFloat
        ) {
            var emittedFirst = false
            for child in item.children {
                switch child {
                case let paragraph as Paragraph:
                    let content = NSMutableAttributedString(string: "")
                    append(emittedFirst ? "\t" : marker + "\t", to: content,
                           style: emittedFirst ? [] : .strong)
                    appendInlineChildren(of: paragraph, to: content)
                    commit(content, paragraphStyle: listParagraphStyle(leftIndent: leftIndent))
                    emittedFirst = true
                case is OrderedList, is UnorderedList:
                    renderBlock(child, leftIndent: leftIndent + listStep)
                default:
                    if !emittedFirst {
                        let line = NSMutableAttributedString(string: "")
                        append(marker, to: line, style: .strong)
                        commit(line, paragraphStyle: listParagraphStyle(leftIndent: leftIndent))
                        emittedFirst = true
                    }
                    renderBlock(child, leftIndent: leftIndent + listStep)
                }
            }
            if !emittedFirst {
                let line = NSMutableAttributedString(string: "")
                append(marker, to: line, style: .strong)
                commit(line, paragraphStyle: listParagraphStyle(leftIndent: leftIndent))
            }
        }

        private mutating func appendTable(_ table: Table, leftIndent: CGFloat) {
            let headers = Array(table.head.cells).map {
                inlineContent(of: $0, inheritedStyle: .strong).string
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let rows = Array(table.body.rows)
            if rows.isEmpty {
                appendTableRow(Array(table.head.cells), headers: [], leftIndent: leftIndent)
                return
            }
            for row in rows {
                appendTableRow(Array(row.cells), headers: headers, leftIndent: leftIndent)
            }
        }

        private mutating func appendTableRow(
            _ cells: [Table.Cell], headers: [String], leftIndent: CGFloat
        ) {
            let content = NSMutableAttributedString(string: "")
            for (column, cell) in cells.enumerated() {
                if column > 0 { append("\n", to: content) }
                if headers.indices.contains(column), !headers[column].isEmpty {
                    append(headers[column] + ": ", to: content, style: .strong,
                           pointSize: basePointSize - 1, color: .secondaryLabelColor)
                }
                appendInlineChildren(of: cell, to: content)
            }
            let style = makeBodyStyle(
                leftIndent: leftIndent + 6, spacingAfter: 9, hangingIndent: leftIndent + 6)
            style.lineSpacing = 1.5
            commit(content, paragraphStyle: style)
        }

        private mutating func inlineContent(
            of markup: any Markup, inheritedStyle: InlineStyle = [],
            pointSize: CGFloat? = nil
        ) -> NSMutableAttributedString {
            let content = NSMutableAttributedString(string: "")
            appendInlineChildren(
                of: markup, to: content, inheritedStyle: inheritedStyle,
                pointSize: pointSize ?? basePointSize)
            return content
        }

        private mutating func appendInlineChildren(
            of markup: any Markup, to target: NSMutableAttributedString,
            inheritedStyle: InlineStyle = [], pointSize: CGFloat? = nil
        ) {
            let size = pointSize ?? basePointSize
            for child in markup.children {
                appendInline(child, to: target, style: inheritedStyle, pointSize: size)
            }
        }

        private mutating func appendInline(
            _ markup: any Markup, to target: NSMutableAttributedString,
            style: InlineStyle, pointSize: CGFloat
        ) {
            switch markup {
            case let text as Markdown.Text:
                let offset = target.length
                append(text.string, to: target, style: style, pointSize: pointSize)
                MarkdownAttributedRenderer.colorReferences(in: text.string, at: offset, of: target)
            case is SoftBreak:
                append(" ", to: target, style: style, pointSize: pointSize)
            case is LineBreak:
                append("\n", to: target, style: style, pointSize: pointSize)
            case let code as InlineCode:
                append(code.code, to: target, style: style.union(.code), pointSize: pointSize,
                       color: .systemBlue, background: inlineCodeBg)
            case let strong as Strong:
                appendInlineChildren(of: strong, to: target, inheritedStyle: style.union(.strong), pointSize: pointSize)
            case let emphasis as Emphasis:
                appendInlineChildren(of: emphasis, to: target, inheritedStyle: style.union(.emphasis), pointSize: pointSize)
            case let strike as Strikethrough:
                appendInlineChildren(of: strike, to: target, inheritedStyle: style.union(.strikethrough), pointSize: pointSize)
            case let link as Link:
                let start = target.length
                appendInlineChildren(of: link, to: target, inheritedStyle: style, pointSize: pointSize)
                let range = NSRange(location: start, length: target.length - start)
                guard range.length > 0 else { return }
                var attrs: [NSAttributedString.Key: Any] = [
                    .foregroundColor: NSColor.linkColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                ]
                if let destination = link.destination, let url = URL(string: destination) {
                    attrs[.link] = url
                }
                target.addAttributes(attrs, range: range)
            case let image as Markdown.Image:
                append("▧ ", to: target, style: style, pointSize: pointSize, color: .secondaryLabelColor)
                let start = target.length
                appendInlineChildren(of: image, to: target, inheritedStyle: style, pointSize: pointSize)
                if target.length == start {
                    append(image.title ?? image.source ?? "Image", to: target,
                           style: style, pointSize: pointSize, color: .secondaryLabelColor)
                }
            case let html as InlineHTML:
                let raw = html.rawHTML
                let isBreak = MarkdownAttributedRenderer.inlineBreak.firstMatch(
                    in: raw, range: NSRange(raw.startIndex..<raw.endIndex, in: raw)) != nil
                append(isBreak ? "\n" : raw, to: target, style: style, pointSize: pointSize)
            default:
                appendInlineChildren(of: markup, to: target, inheritedStyle: style, pointSize: pointSize)
            }
        }

        private mutating func append(
            _ string: String, to target: NSMutableAttributedString,
            style: InlineStyle = [], pointSize: CGFloat? = nil,
            color: NSColor = .labelColor, background: NSColor? = nil
        ) {
            guard !string.isEmpty else { return }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font(for: style, pointSize: pointSize ?? basePointSize),
                .foregroundColor: color,
            ]
            if style.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let background { attributes[.backgroundColor] = background }
            target.append(NSAttributedString(string: string, attributes: attributes))
        }

        private mutating func font(for style: InlineStyle, pointSize: CGFloat? = nil) -> NSFont {
            let size = pointSize ?? basePointSize
            let key = FontKey(style: style.rawValue & 0x07, sizeTenths: Int((size * 10).rounded()))
            if let cached = fontCache[key] { return cached }
            let weight: NSFont.Weight = style.contains(.strong) ? .semibold : .regular
            let base = style.contains(.code)
                ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
                : NSFont.systemFont(ofSize: size, weight: weight)
            let resolved: NSFont
            if style.contains(.emphasis) {
                resolved = NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(.italic), size: size) ?? base
            } else {
                resolved = base
            }
            fontCache[key] = resolved
            return resolved
        }

        private mutating func commit(
            _ content: NSMutableAttributedString, paragraphStyle: NSParagraphStyle
        ) {
            guard content.length > 0 else { return }
            append("\n", to: content)
            content.addAttribute(
                .paragraphStyle, value: paragraphStyle,
                range: NSRange(location: 0, length: content.length))
            output.append(content)
        }

        private mutating func cachedBodyStyle(
            leftIndent: CGFloat, spacingAfter: CGFloat, hangingIndent: CGFloat? = nil
        ) -> NSParagraphStyle {
            let hang = hangingIndent ?? leftIndent
            let key = StyleKey(leftIndent: Int(leftIndent), spacingAfter: Int(spacingAfter), hangingIndent: Int(hang))
            if let cached = styleCache[key] { return cached }
            let style = makeBodyStyle(leftIndent: leftIndent, spacingAfter: spacingAfter, hangingIndent: hang)
            styleCache[key] = style
            return style
        }

        private func makeBodyStyle(
            leftIndent: CGFloat, spacingAfter: CGFloat, hangingIndent: CGFloat? = nil
        ) -> NSMutableParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.alignment = .natural
            style.lineBreakMode = .byWordWrapping
            style.lineSpacing = 2
            style.paragraphSpacing = spacingAfter
            style.firstLineHeadIndent = leftIndent
            style.headIndent = hangingIndent ?? leftIndent
            return style
        }

        private func listParagraphStyle(leftIndent: CGFloat) -> NSMutableParagraphStyle {
            let contentIndent = leftIndent + listStep
            let style = makeBodyStyle(
                leftIndent: leftIndent, spacingAfter: 3, hangingIndent: contentIndent)
            style.tabStops = [NSTextTab(textAlignment: .left, location: contentIndent)]
            style.defaultTabInterval = listStep
            return style
        }
    }
}
