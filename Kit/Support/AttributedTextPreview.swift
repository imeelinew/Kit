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
    var wrapsLines = false

    var body: some View {
        let text = layout.attributedText
        AttributedTextPreview(
            nsAttributed: query.isEmpty ? text : SearchHighlight.applying(to: text, query: query),
            contentID: PreviewContentID(source: text.string, query: query), wrapsLines: wrapsLines)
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
    @Entry var previewTextSelectable = true
}

/// Read-only attributed preview text backed directly by AppKit `NSTextView`.
struct AttributedTextPreview: NSViewRepresentable {
    private let nsAttributed: NSAttributedString
    private let contentID: PreviewContentID
    private let fontSize: CGFloat?
    private let wrapsLines: Bool
    private let preStyled: Bool

    init(
        nsAttributed: NSAttributedString, contentID: PreviewContentID,
        fontSize: CGFloat? = nil, wrapsLines: Bool = true, preStyled: Bool = true
    ) {
        self.nsAttributed = nsAttributed
        self.contentID = contentID
        self.fontSize = fontSize
        self.wrapsLines = wrapsLines
        self.preStyled = preStyled
    }

    final class Coordinator {
        fileprivate var lastInput: Input?
    }

    fileprivate struct Input: Equatable {
        let contentID: PreviewContentID
        let fontSize: CGFloat
        let colorScheme: ColorScheme
        let contrast: ColorSchemeContrast
        let accent: NSColor
        let wrapsLines: Bool
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PreviewTextScrollView {
        let scrollView = PreviewTextScrollView()
        scrollView.wrapsLines = wrapsLines
        scrollView.textView.isSelectable = context.environment.previewTextSelectable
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
        scrollView.wrapsLines = wrapsLines
        if scrollView.textView.isSelectable != environment.previewTextSelectable {
            scrollView.textView.isSelectable = environment.previewTextSelectable
        }
        let resolvedFontSize = fontSize ?? NSFont.preferredFont(forTextStyle: .subheadline).pointSize
        let input = Input(
            contentID: contentID, fontSize: resolvedFontSize,
            colorScheme: environment.colorScheme, contrast: environment.colorSchemeContrast,
            accent: NSColor.controlAccentColor, wrapsLines: wrapsLines)
        guard context.coordinator.lastInput != input else { return }

        let textView = scrollView.textView
        let sameSource = context.coordinator.lastInput?.contentID.source == contentID.source
        let previousSelection = textView.selectedRange()
        let styled = preStyled ? nsAttributed : Self.fillDefaults(nsAttributed, fontSize: fontSize)
        textView.textStorage?.setAttributedString(styled)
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

    private static func fillDefaults(
        _ attributed: NSAttributedString, fontSize: CGFloat?
    ) -> NSAttributedString {
        guard attributed.length > 0 else { return attributed }
        let mutable = NSMutableAttributedString(attributedString: attributed)
        let full = NSRange(location: 0, length: mutable.length)
        let font = fontSize.map { NSFont.systemFont(ofSize: $0) }
            ?? NSFont.preferredFont(forTextStyle: .subheadline)
        mutable.beginEditing()
        mutable.enumerateAttribute(.font, in: full) { value, range, _ in
            if value == nil { mutable.addAttribute(.font, value: font, range: range) }
        }
        mutable.enumerateAttribute(.foregroundColor, in: full) { value, range, _ in
            if value == nil { mutable.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range) }
        }
        mutable.endEditing()
        NerdSymbolsFont.applyFallback(to: mutable, baseFont: font)
        return mutable
    }
}

final class PreviewTextScrollView: KitScrollView {
    let textView = PreviewTextView()
    private static let fadeHeight: CGFloat = 16
    private var lastVerticalOffset: CGFloat = 0

    var wrapsLines = true {
        didSet {
            guard wrapsLines != oldValue else { return }
            hasHorizontalScroller = !wrapsLines
            horizontalScrollElasticity = wrapsLines ? .none : .automatic
            needsLayout = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        edgeDissolve = .bottom(Self.fadeHeight)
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
        updateDocumentGeometry()
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        guard clipView === contentView,
            clipView.bounds.minY != lastVerticalOffset
        else { return }
        lastVerticalOffset = clipView.bounds.minY
        // Recompute document bounds asynchronously if newly revealed non-contiguous lines
        // exceed the current text frame, avoiding layout mutations during a display pass.
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            let used = lm.usedRect(for: tc)
            let needsWidth = !wrapsLines && ceil(used.maxX) + PreviewTextView.trailingGutter > textView.frame.width
            let needsHeight = ceil(used.height) + Self.fadeHeight > textView.frame.height
            if needsWidth || needsHeight {
                DispatchQueue.main.async { [weak self] in
                    self?.needsLayout = true
                }
            }
        }
    }

    func contentHeight(width: CGFloat, limit: CGFloat) -> CGFloat {
        guard let textContainer = textView.textContainer else { return limit }
        let size = containerSize(for: width)
        if textContainer.containerSize != size { textContainer.containerSize = size }
        textView.layoutManager?.ensureLayout(
            forBoundingRect: NSRect(x: 0, y: 0, width: width, height: limit), in: textContainer)
        return min(limit, textView.intrinsicContentSize.height)
    }

    func updateDocumentGeometry() {
        let width = contentSize.width
        guard width > 0, let textContainer = textView.textContainer else { return }

        let size = containerSize(for: width)
        if textContainer.containerSize != size { textContainer.containerSize = size }
        textView.layoutManager?.ensureLayout(
            forBoundingRect: contentView.bounds.insetBy(dx: 0, dy: -Self.fadeHeight),
            in: textContainer)
        let contentHeight = textView.intrinsicContentSize.height
        let overflows = contentHeight > contentSize.height
        let height = max(contentSize.height, contentHeight + (overflows ? Self.fadeHeight : 0))
        var documentWidth = width
        if !wrapsLines, let layoutManager = textView.layoutManager {
            let textWidth = layoutManager.usedRect(for: textContainer).maxX
            documentWidth = max(width, ceil(textWidth) + PreviewTextView.trailingGutter)
        }
        let documentSize = NSSize(width: documentWidth, height: height)
        if textView.frame.size != documentSize { textView.setFrameSize(documentSize) }
        updateScrollAppearance()
    }

    private func containerSize(for width: CGFloat) -> NSSize {
        NSSize(
            width: wrapsLines ? max(1, width - PreviewTextView.trailingGutter) : .greatestFiniteMagnitude,
            height: .greatestFiniteMagnitude)
    }
}

@MainActor
protocol PreviewSelectionOwner: AnyObject {
    var isPreviewSelectionCurrent: Bool { get }
}

final class PreviewTextView: NSTextView {
    static let trailingGutter: CGFloat = 16

    var canCopyCurrentSelection: Bool {
        guard isSelectable, selectedRange().length > 0 else { return false }
        var ancestor = superview
        while let view = ancestor {
            if let owner = view as? any PreviewSelectionOwner {
                return owner.isPreviewSelectionCurrent
            }
            ancestor = view.superview
        }
        return true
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

    override func layout() {
        super.layout()
        let wraps = (enclosingScrollView as? PreviewTextScrollView)?.wrapsLines ?? true
        if wraps, let textContainer,
            abs(textContainer.size.width - max(1, bounds.width - Self.trailingGutter)) > 0.5
        {
            textContainer.size = NSSize(
                width: max(1, bounds.width - Self.trailingGutter),
                height: CGFloat.greatestFiniteMagnitude)
            invalidateIntrinsicContentSize()
        }
    }
}
