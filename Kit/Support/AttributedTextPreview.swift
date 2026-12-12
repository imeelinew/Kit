import AppKit
import CoreText
import SwiftUI
import wchar_h
import xlocale

enum ClipboardPreviewFont {
    private static let registration: Void = {
        guard let url = Bundle.main.url(forResource: "JetBrainsMono-Regular", withExtension: "ttf")
        else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()

    static func regular(ofSize size: CGFloat) -> NSFont {
        _ = registration
        return NSFont(name: "JetBrainsMono-Regular", size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
}

struct TerminalTextPreview: View, Equatable {
    let layout: TerminalTextLayout
    var query = ""

    var body: some View {
        let text = layout.attributedText
        AttributedTextPreview(
            nsAttributed: query.isEmpty ? text : SearchHighlight.applying(to: text, query: query),
            contentID: PreviewContentID(source: text.string, query: query))
    }
}

/// Publishes an immutable attributed string from the preview worker
struct TerminalTextLayout: Equatable, @unchecked Sendable {
    let attributedText: NSAttributedString

    nonisolated(unsafe) private static let ctypeLocale: locale_t? = newlocale(LC_CTYPE_MASK, "en_US.UTF-8", nil)

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.attributedText === rhs.attributedText
    }

    init(_ source: String) {
        let pointSize = NSFont.preferredFont(forTextStyle: .subheadline).pointSize
        let font = ClipboardPreviewFont.regular(ofSize: pointSize)
        let cellWidth = Self.advance(of: " ", font: font)
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = .leftToRight
        style.tabStops = []
        style.defaultTabInterval = cellWidth * 8
        style.minimumLineHeight = Self.lineHeight(for: font)
        style.maximumLineHeight = style.minimumLineHeight
        let result = NSMutableAttributedString(string: source, attributes: [
            .font: font, .foregroundColor: NSColor.labelColor,
            .ligature: 0, .paragraphStyle: style.copy(),
        ])
        MarkdownAttributedRenderer.colorTerminalText(result)
        NerdSymbolsFont.applyFallback(to: result, baseFont: font)
        Self.alignCharacters(in: source, result: result, font: font, cellWidth: cellWidth)
        attributedText = result
    }

    private static func alignCharacters(
        in source: String, result: NSMutableAttributedString, font: NSFont, cellWidth: CGFloat
    ) {
        guard source.utf8.count <= CodeSyntaxHighlighter.maximumHighlightedBytes,
            !source.utf8.allSatisfy({ $0 < 0x80 }),
            let locale = ctypeLocale
        else { return }

        // Fallback glyph advances can differ from the terminal's one- or two-cell widths
        var adjustments: [Character: CGFloat] = [:]
        var offset = 0
        result.beginEditing()
        defer { result.endEditing() }
        for character in source {
            guard !Task.isCancelled else { return }
            if character.unicodeScalars.count == 1, character.asciiValue != nil {
                offset += 1
                continue
            }
            let length = character.utf16.count
            let range = NSRange(location: offset, length: length)
            offset += length
            guard !character.isNewline else { continue }

            let adjustment: CGFloat
            if let cached = adjustments[character] {
                adjustment = cached
            } else {
                let scalars = character.unicodeScalars
                let columns = scalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
                    ? 2 : scalars.reduce(0) { max($0, Int(wcwidth_l(wchar_t($1.value), locale))) }
                let glyphFont = (result.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? font
                adjustment = columns > 0
                    ? CGFloat(columns) * cellWidth - advance(of: String(character), font: glyphFont) : 0
                adjustments[character] = adjustment
            }
            if abs(adjustment) > 0.01 { result.addAttribute(.kern, value: adjustment, range: range) }
        }
    }

    private static func advance(of text: String, font: NSFont) -> CGFloat {
        let value = NSAttributedString(string: text, attributes: [.font: font, .ligature: 0])
        let line = CTLineCreateWithAttributedString(value as CFAttributedString)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    static func lineHeight(for font: NSFont) -> CGFloat {
        ceil(max(font.ascender - font.descender + font.leading, font.pointSize * 1.35))
    }
}

/// Identifies the logical input for preview diffing.
struct PreviewContentID: Hashable {
    let source: String
    let query: String
}

extension EnvironmentValues {
    @Entry var previewBottomFade: CGFloat = 0
}

/// Read-only attributed preview text backed directly by AppKit `NSTextView`.
struct AttributedTextPreview: NSViewRepresentable {
    let nsAttributed: NSAttributedString
    let contentID: PreviewContentID
    var fontSize: CGFloat?

    final class Coordinator {
        fileprivate var lastInput: Input?
    }

    fileprivate struct Input: Equatable {
        let contentID: PreviewContentID
        let fontSize: CGFloat
        let colorScheme: ColorScheme
        let contrast: ColorSchemeContrast
        let accent: NSColor
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PreviewTextScrollView {
        let scrollView = PreviewTextScrollView()
        let fade = context.environment.previewBottomFade
        if fade > 0 { scrollView.edgeDissolve = EdgeDissolve(height: fade) }
        return scrollView
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView: PreviewTextScrollView, context: Context
    ) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height,
            width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: nsView.contentHeight(width: width, limit: height))
    }

    static func dismantleNSView(_ scrollView: PreviewTextScrollView, coordinator: Coordinator) {
        // SwiftUI can retain detached AppKit views for reuse; release their heavy text immediately.
        scrollView.textView.textStorage?.setAttributedString(NSAttributedString(string: ""))
        coordinator.lastInput = nil
    }

    func updateNSView(_ scrollView: PreviewTextScrollView, context: Context) {
        let environment = context.environment
        let resolvedFontSize = fontSize ?? NSFont.preferredFont(forTextStyle: .subheadline).pointSize
        let input = Input(
            contentID: contentID, fontSize: resolvedFontSize,
            colorScheme: environment.colorScheme, contrast: environment.colorSchemeContrast,
            accent: NSColor.controlAccentColor)
        guard context.coordinator.lastInput != input else { return }

        let textView = scrollView.textView
        let sameSource = context.coordinator.lastInput?.contentID.source == contentID.source
        let previousSelection = textView.selectedRange()
        textView.textStorage?.setAttributedString(nsAttributed)
        if !sameSource {
            textView.setSelectedRange(NSRange(location: 0, length: 0))
        } else if previousSelection.location != NSNotFound {
            let length = textView.string.utf16.count
            let location = min(previousSelection.location, length)
            let selectionLength = min(previousSelection.length, length - location)
            textView.setSelectedRange(NSRange(location: location, length: selectionLength))
        }
        textView.invalidateIntrinsicContentSize()
        context.coordinator.lastInput = input
        scrollView.updateDocumentGeometry()
    }
}

final class PreviewTextScrollView: KitScrollView {
    let textView = PreviewTextView()
    private var viewportSize = NSSize.zero
    private var preparedBounds = NSRect.zero
    private var layoutQueued = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        horizontalScrollElasticity = .none

        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.allowsUndo = false
        // PreviewTextScrollView owns document sizing in `updateDocumentGeometry()`.
        // Leaving TextKit auto-resizing enabled causes `NSLayoutManager._resizeTextViewForTextContainer:`
        // to call `setFrameSize:` inside `NSTextView.drawRect:`, which crashes macOS 27 NSPopover's
        // strict NSDisplayCycle layout-during-draw check on overflowing text.
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = []
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainerInset = .zero
        textView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        installDocumentView(textView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if contentSize != viewportSize || !preparedBounds.contains(contentView.bounds) {
            updateDocumentGeometry()
        }
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        guard clipView === contentView, !layoutQueued, !clipView.bounds.isEmpty,
            !preparedBounds.contains(clipView.bounds)
        else { return }

        // Keep frame changes outside AppKit's display pass and coalesce fast scroll events.
        layoutQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            layoutQueued = false
            if !preparedBounds.contains(contentView.bounds) { updateDocumentGeometry() }
        }
    }

    func contentHeight(width: CGFloat, limit: CGFloat) -> CGFloat {
        guard let textContainer = textView.textContainer else { return limit }
        let size = containerSize(for: width)
        if textContainer.containerSize != size {
            textContainer.containerSize = size
            preparedBounds = .zero
        }
        textView.layoutManager?.ensureLayout(
            forBoundingRect: NSRect(x: 0, y: 0, width: width, height: limit), in: textContainer)
        return min(limit, textView.intrinsicContentSize.height)
    }

    func updateDocumentGeometry() {
        let width = contentSize.width
        guard width > 0, let textContainer = textView.textContainer else { return }

        let size = containerSize(for: width)
        if textContainer.containerSize != size { textContainer.containerSize = size }
        // Lay out one screen ahead and behind. Refill only after half a screen of movement.
        let visible = contentView.bounds
        viewportSize = contentSize
        preparedBounds = visible.insetBy(dx: 0, dy: -visible.height / 2)
        textView.layoutManager?.ensureLayout(
            forBoundingRect: visible.insetBy(dx: 0, dy: -visible.height), in: textContainer)
        let contentHeight = textView.intrinsicContentSize.height
        let height = contentHeight > contentSize.height
            ? contentHeight + (edgeDissolve?.height ?? 0) : contentSize.height
        let documentSize = NSSize(width: width, height: height)
        if textView.frame.size != documentSize { textView.setFrameSize(documentSize) }
    }

    private func containerSize(for width: CGFloat) -> NSSize {
        NSSize(
            width: max(1, width - PreviewTextView.trailingGutter),
            height: .greatestFiniteMagnitude)
    }
}

final class PreviewTextView: NSTextView {
    static let trailingGutter: CGFloat = 16

    var canCopyCurrentSelection: Bool {
        isSelectable && selectedRange().length > 0
    }

    override func copy(_ sender: Any?) {
        guard canCopyCurrentSelection else { return }
        let pasteboard = NSPasteboard.general
        let previousChangeCount = pasteboard.changeCount
        super.copy(sender)
        if pasteboard.changeCount != previousChangeCount {
            Paster.markCurrentPasteboardSelection()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        isSelectable ? super.menu(for: event) : nil
    }

    override func paste(_ sender: Any?) {}
    override func pasteAsPlainText(_ sender: Any?) {}
    override func pasteAsRichText(_ sender: Any?) {}

    override var intrinsicContentSize: NSSize {
        guard let layoutManager, let textContainer else {
            return NSSize(width: NSView.noIntrinsicMetric, height: 0)
        }
        let used = layoutManager.usedRect(for: textContainer)
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(used.height))
    }
}
