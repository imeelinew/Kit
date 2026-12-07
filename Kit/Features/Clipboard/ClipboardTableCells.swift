import AppKit
import CoreText
import QuartzCore

final class ClipboardSectionCellView: NSTableCellView {
    private let titleLabel = NSTextField(labelWithString: "")
    private var topConstraint: NSLayoutConstraint!
    private var centerYConstraint: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        let size = NSFont.preferredFont(forTextStyle: .subheadline).pointSize
        titleLabel.font = .systemFont(ofSize: size, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        topConstraint = titleLabel.topAnchor.constraint(equalTo: topAnchor)
        centerYConstraint = titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            topConstraint,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, isFirst: Bool, centered: Bool = false) {
        if titleLabel.stringValue != title { titleLabel.stringValue = title }
        topConstraint.constant = isFirst ? Theme.Spacing.xs : Theme.Spacing.sectionSpacing
        guard centerYConstraint.isActive != centered else { return }
        NSLayoutConstraint.deactivate([topConstraint, centerYConstraint])
        NSLayoutConstraint.activate([centered ? centerYConstraint : topConstraint])
    }
}

final class ClipboardItemCellView: NSTableCellView {
    private final class VerticallyCenteredTextCell: NSTextFieldCell {
        override func drawingRect(forBounds rect: NSRect) -> NSRect {
            var drawingRect = super.drawingRect(forBounds: rect)
            let textHeight = cellSize(forBounds: rect).height
            drawingRect.origin.y = rect.midY - textHeight / 2
            drawingRect.size.height = textHeight
            return drawingRect
        }
    }

    private struct TitleState: Equatable {
        let item: ClipboardItem
        let query: String
        let locale: Locale
    }

    private enum HighlightMotion {
        static let fillAlpha: CGFloat = 0.11
        static let briefVisitThreshold: CFTimeInterval = 0.06
        static let enterDuration: CFTimeInterval = 0.19
        static let exitDuration: CFTimeInterval = 0.24
        static let tracePeak: Float = 0.45
        static let traceDuration: CFTimeInterval = 0.22
    }

    /// AppKit may replace backing layers while retaining the cell across presentations.
    /// Keep the fill in its drawing lifecycle and opacity in NSView's persistent alphaValue.
    private final class HighlightView: NSView {
        override var wantsUpdateLayer: Bool { true }

        override func updateLayer() {
            guard let layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.cornerRadius = Theme.Radius.row
            layer.cornerCurve = .continuous
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer.backgroundColor = NSColor.labelColor.withAlphaComponent(HighlightMotion.fillAlpha).cgColor
            }
            CATransaction.commit()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }
    }

    private final class FixedTitleField: NSTextField {
        override var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
        }
    }

    private let highlightView = HighlightView()
    private let thumbnailView = ClipboardThumbnailView()
    private let missingFileIndicator = NSImageView()
    private var titleTrailingConstraint: NSLayoutConstraint!
    private var fileStatusTask: Task<Void, Never>?

    private let titleLabel = FixedTitleField(labelWithString: "")
    private var fullTitle = NSAttributedString(string: "")
    private var standardConstraints: [NSLayoutConstraint] = []
    private var imageConstraints: [NSLayoutConstraint] = []
    private var usesImageLayout = false
    private var imageLayoutActive = false
    private var onFileStatusChange: ((Bool) -> Void)?
    private var truncatesFromHead = false
    private var renderedTitleWidth: CGFloat = -1
    private var representedID: ClipboardItem.ID?
    private var titleState: TitleState?
    private var selected = false
    private var hovered = false
    private var highlighted = false
    private var fadeToken = 0
    private var entranceQueued = false
    private var selectionBeganAt: CFTimeInterval?
    private static let titleFont = ClipboardPreviewFont.regular(
        ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize + 1)
    private static let missingFileSymbol = NSImage(
        systemSymbolName: "exclamationmark.octagon", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        highlightView.wantsLayer = true
        highlightView.layerContentsRedrawPolicy = .onSetNeedsDisplay
        highlightView.translatesAutoresizingMaskIntoConstraints = false

        thumbnailView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.cell = VerticallyCenteredTextCell(textCell: "")
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isBordered = false
        titleLabel.drawsBackground = false
        titleLabel.font = Self.titleFont
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byClipping
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.usesSingleLineMode = true
        titleLabel.cell?.wraps = false
        titleLabel.cell?.isScrollable = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField = titleLabel

        addSubview(highlightView)
        addSubview(thumbnailView)
        addSubview(titleLabel)

        missingFileIndicator.image = Self.missingFileSymbol
        missingFileIndicator.contentTintColor = .secondaryLabelColor
        missingFileIndicator.translatesAutoresizingMaskIntoConstraints = false
        missingFileIndicator.isHidden = true
        missingFileIndicator.setAccessibilityElement(true)
        missingFileIndicator.setAccessibilityRole(.image)
        addSubview(missingFileIndicator)
        titleTrailingConstraint = titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)

        NSLayoutConstraint.activate([
            highlightView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            highlightView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            highlightView.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Spacing.xxs),
            highlightView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Spacing.xxs),

            thumbnailView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            titleTrailingConstraint,
            missingFileIndicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            missingFileIndicator.centerYAnchor.constraint(
                equalTo: titleLabel.centerYAnchor),
            missingFileIndicator.widthAnchor.constraint(equalToConstant: 18),
            missingFileIndicator.heightAnchor.constraint(equalToConstant: 18),
            titleLabel.heightAnchor.constraint(equalToConstant: Theme.Size.rowIcon),
        ])
        standardConstraints = [
            thumbnailView.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbnailView.widthAnchor.constraint(equalToConstant: Theme.Size.rowIcon),
            thumbnailView.heightAnchor.constraint(equalToConstant: Theme.Size.rowIcon),

            titleLabel.leadingAnchor.constraint(
                equalTo: thumbnailView.trailingAnchor, constant: Theme.Spacing.lg),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ]
        imageConstraints = [
            thumbnailView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            thumbnailView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            thumbnailView.heightAnchor.constraint(equalToConstant: 56),
            titleLabel.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor),
            titleLabel.topAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: 4),
        ]
        NSLayoutConstraint.activate(standardConstraints)
        setHighlightOpacity(0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        renderTitle()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        fileStatusTask?.cancel()
        fileStatusTask = nil
        setFileMissing(false)
        onFileStatusChange = nil
        representedID = nil
        titleState = nil
        selected = false
        hovered = false
        highlighted = false
        setHighlightOpacity(0)
        titleLabel.isHidden = false
        fullTitle = NSAttributedString(string: "")
        renderedTitleWidth = -1
        thumbnailView.prepareForReuse()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        thumbnailView.refreshAppearance()
    }

    func configure(
        item: ClipboardItem, selected: Bool, query: String, imageURL: URL?, locale: Locale,
        store: ClipboardStore? = nil, fileMissing: Bool = false,
        onFileStatusChange: ((Bool) -> Void)? = nil
    ) {
        if representedID != item.id {
            // Reused cells must never carry a previous item's highlight or pending fade.
            fileStatusTask?.cancel()
            fileStatusTask = nil
            setFileMissing(false)
            representedID = item.id
            self.selected = false
            hovered = false
            highlighted = false
            setHighlightOpacity(0)
        }
        self.onFileStatusChange = onFileStatusChange
        setFileMissing(fileMissing)
        setSelected(selected)
        updateTitle(item: item, query: query, locale: locale)
        thumbnailView.configure(item: item, imageURL: imageURL, store: store)
        refreshFileStatus(item: item, store: store)
    }

    func updateTitle(item: ClipboardItem, query: String, locale: Locale) {
        let state = TitleState(item: item, query: query, locale: locale)
        guard state != titleState else { return }
        titleState = state
        missingFileIndicator.setAccessibilityLabel(AppLocalization.string("File Not Found", locale: locale))
        let customTitle = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCustomTitle = customTitle?.isEmpty == false
        let isImage = item.hasImagePreview
        let showsImageTitle = isImage && (hasCustomTitle || item.isFileBacked)
        usesImageLayout = isImage
        updateRowLayout()
        titleLabel.isHidden = isImage && !showsImageTitle
        let title = Self.listTitle(for: item, customTitle: customTitle, locale: locale)
        // Keep inline image rows identifiable to VoiceOver without a redundant visible label.
        thumbnailView.setAccessibilityElement(isImage)
        thumbnailView.setAccessibilityRole(isImage ? .image : .unknown)
        thumbnailView.setAccessibilityLabel(isImage ? item.displayTitle(locale: locale) : nil)
        truncatesFromHead = item.kind == .path && !hasCustomTitle
        fullTitle = SearchHighlight.nsAttributed(
            title, query: query, font: Self.titleFont)
        renderedTitleWidth = -1
        renderTitle()
    }

    func refreshThumbnail(item: ClipboardItem, imageURL: URL?, store: ClipboardStore? = nil) {
        guard item.isFileBacked else { return }
        thumbnailView.configure(item: item, imageURL: imageURL, store: store)
        refreshFileStatus(item: item, store: store)
    }

    isolated deinit { fileStatusTask?.cancel() }

    private func setFileMissing(_ missing: Bool) {
        guard missingFileIndicator.isHidden == missing else { return }
        missingFileIndicator.isHidden = !missing
        titleTrailingConstraint.constant = missing ? -46 : -16
        updateRowLayout()
        renderedTitleWidth = -1
        needsLayout = true
    }

    private func updateRowLayout() {
        let expanded = usesImageLayout && missingFileIndicator.isHidden
        guard imageLayoutActive != expanded else { return }
        imageLayoutActive = expanded
        NSLayoutConstraint.deactivate(expanded ? standardConstraints : imageConstraints)
        NSLayoutConstraint.activate(expanded ? imageConstraints : standardConstraints)
    }

    private func refreshFileStatus(item: ClipboardItem, store: ClipboardStore?) {
        guard item.isFileBacked else {
            setFileMissing(false)
            return
        }
        guard fileStatusTask == nil else { return }
        let bookmarks = store?.fileBookmarks(for: item.id) ?? [:]
        fileStatusTask = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .utility) {
                ClipboardFileReference.prepare(
                    urls: item.fileURLs, bookmarks: bookmarks, refreshCredentials: false)
                    .states.contains(.missing)
            }
            let missing = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self, representedID == item.id else { return }
            fileStatusTask = nil
            setFileMissing(missing)
            onFileStatusChange?(missing)
        }
    }

    static func rowHeight(for item: ClipboardItem, fileMissing: Bool = false) -> CGFloat {
        guard item.hasImagePreview, !fileMissing else { return 36 }
        let hasCustomTitle = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty == false
        return item.isFileBacked || hasCustomTitle ? 92 : 72
    }

    private func renderTitle() {
        var width = titleLabel.bounds.width
        if let clipView = enclosingScrollView?.contentView {
            let visibleBounds = convert(clipView.bounds, from: clipView)
            width = min(width, visibleBounds.maxX - titleLabel.frame.minX - 16)
        }
        guard width > 0, abs(width - renderedTitleWidth) > 0.5 else { return }
        renderedTitleWidth = width
        // The table can clip a cell before NSTextField gets a chance to draw its own ellipsis.
        titleLabel.attributedStringValue = Self.truncatedTitle(
            fullTitle, toFit: width - 3, fromHead: truncatesFromHead,
            font: Self.titleFont)
    }

    private static let ellipsisText = NSAttributedString(
        string: "…", attributes: [.font: titleFont, .foregroundColor: NSColor.labelColor])
    private static let ellipsisWidth: CGFloat = {
        let line = CTLineCreateWithAttributedString(ellipsisText)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }()

    private static func truncatedTitle(
        _ full: NSAttributedString, toFit width: CGFloat, fromHead: Bool, font: NSFont
    ) -> NSAttributedString {
        guard full.length > 0 else { return full }
        let line = CTLineCreateWithAttributedString(full)
        let fullWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard fullWidth > width else { return full }

        let available = max(0, width - ellipsisWidth)
        guard available > 0 else { return ellipsisText }
        let nsString = full.string as NSString
        let length = full.length

        if fromHead {
            let dropX = fullWidth - available
            var start = CTLineGetStringIndexForPosition(line, CGPoint(x: dropX, y: 0))
            if start == kCFNotFound { start = length }
            start = max(0, min(length, start))
            if start < length {
                let cluster = nsString.rangeOfComposedCharacterSequence(at: start)
                if cluster.location < start { start = NSMaxRange(cluster) }
            }
            while start < length {
                let offset = CTLineGetOffsetForStringIndex(line, start, nil)
                if fullWidth - offset <= available + 0.25 { break }
                start = NSMaxRange(nsString.rangeOfComposedCharacterSequence(at: start))
            }
            guard start < length else { return ellipsisText }
            let result = NSMutableAttributedString(attributedString: ellipsisText)
            result.append(full.attributedSubstring(from: NSRange(location: start, length: length - start)))
            return result
        } else {
            var end = CTLineGetStringIndexForPosition(line, CGPoint(x: available, y: 0))
            if end == kCFNotFound { end = 0 }
            end = max(0, min(length, end))
            if end > 0, end < length {
                let cluster = nsString.rangeOfComposedCharacterSequence(at: end)
                if cluster.location < end { end = cluster.location }
            }
            while end > 0 {
                let offset = CTLineGetOffsetForStringIndex(line, end, nil)
                if offset <= available + 0.25 { break }
                end = nsString.rangeOfComposedCharacterSequence(at: end - 1).location
            }
            guard end > 0 else { return ellipsisText }
            let result = NSMutableAttributedString(
                attributedString: full.attributedSubstring(from: NSRange(location: 0, length: end)))
            result.append(ellipsisText)
            return result
        }
    }

    private static func listTitle(
        for item: ClipboardItem, customTitle: String?, locale: Locale
    ) -> String {
        if let customTitle, !customTitle.isEmpty { return boundedTitle(customTitle) }

        switch item.kind {
        case .image:
            return item.defaultTitle(locale: locale)
        case .path:
            return item.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        case .file:
            return item.defaultTitle(locale: locale)
        case .link:
            let text = item.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let url = URL(string: text), let host = url.host else { return text }
            var title = host.lowercased().hasPrefix("www.") ? String(host.dropFirst(4)) : host
            if let port = url.port { title += ":\(port)" }
            if url.path != "/" { title += url.path }
            if let query = url.query, !query.isEmpty { title += "?\(query)" }
            if let fragment = url.fragment, !fragment.isEmpty { title += "#\(fragment)" }
            return boundedTitle(title)
        case .text, .markdown:
            let text = item.text ?? ""
            let sample = text.prefix(201)
            let lineEnd = sample.firstIndex(where: \.isNewline) ?? sample.endIndex
            let line = String(sample[..<lineEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
            let visible = String(line.prefix(200))
            let hasMore = lineEnd < sample.endIndex
                ? text.index(after: lineEnd) < text.endIndex : sample.count > 200
            return hasMore ? visible + "…" : visible
        }
    }

    private static func boundedTitle(_ title: String) -> String {
        let prefix = title.prefix(513)
        return prefix.count > 512 ? String(prefix.prefix(512)) + "…" : title
    }

    func setSelected(_ selected: Bool) {
        self.selected = selected
        updateHighlight(animated: true)
    }

    func setHovered(_ hovered: Bool, animated: Bool = true) {
        self.hovered = hovered
        updateHighlight(animated: animated)
    }

    private func updateHighlight(animated: Bool) {
        let highlighted = selected || hovered
        // Offscreen preparation must produce a finished first frame, not enqueue a fade
        // that starts only after the palette has already appeared.
        guard window?.isVisible == true else {
            self.highlighted = highlighted
            setHighlightOpacity(highlighted ? 1 : 0)
            return
        }
        guard self.highlighted != highlighted else { return }
        guard animated else {
            self.highlighted = highlighted
            setHighlightOpacity(highlighted ? 1 : 0)
            return
        }
        let briefVisit = !highlighted && (
            entranceQueued
                || selectionBeganAt.map {
                    CACurrentMediaTime() - $0 < HighlightMotion.briefVisitThreshold
                } == true
        )
        self.highlighted = highlighted
        entranceQueued = highlighted
        selectionBeganAt = highlighted ? CACurrentMediaTime() : nil
        fadeToken += 1
        let token = fadeToken
        // The scroll view disables layer actions while scrolling. Start the explicit fade after
        // that transaction, and ignore it if the cell has since been reused or changed again.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.fadeToken == token else { return }
            self.entranceQueued = false
            if briefVisit {
                self.animateBriefVisit()
            } else {
                self.animateHighlight(to: self.highlighted ? 1 : 0)
            }
        }
    }

    func animateKindChange() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            let layer = thumbnailView.layer
        else { return }
        Theme.Motion.rise(layer, lift: 3, scale: 0.72, key: "kitKindPop")
    }

    private func setHighlightOpacity(_ opacity: Float) {
        fadeToken += 1
        entranceQueued = false
        selectionBeganAt = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlightView.layer?.removeAnimation(forKey: "hoverFade")
        highlightView.layer?.removeAnimation(forKey: "hoverScale")
        highlightView.layer?.transform = CATransform3DIdentity
        highlightView.alphaValue = CGFloat(opacity)
        CATransaction.commit()
    }

    private func animateHighlight(to opacity: Float) {
        guard let layer = highlightView.layer else { return }
        let current = layer.presentation()?.opacity ?? layer.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlightView.alphaValue = CGFloat(opacity)
        layer.transform = CATransform3DIdentity
        layer.removeAnimation(forKey: "hoverFade")
        layer.removeAnimation(forKey: "hoverScale")
        guard abs(current - opacity) > 0.01 else {
            CATransaction.commit()
            return
        }
        let entering = opacity > current
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = current
        animation.toValue = opacity
        animation.duration = entering
            ? HighlightMotion.enterDuration : HighlightMotion.exitDuration
        animation.timingFunction = entering
            ? CAMediaTimingFunction(controlPoints: 0.17, 0.82, 0.25, 1)
            : CAMediaTimingFunction(controlPoints: 0.32, 0, 0.68, 1)
        layer.add(animation, forKey: "hoverFade")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !layer.bounds.isEmpty {
            if entering {
                let start = current > 0.05
                    ? (layer.presentation()?.transform ?? Theme.Motion.scaled(layer, by: 0.965))
                    : Theme.Motion.scaled(layer, by: 0.965)
                let scale = Theme.Motion.spring(
                    "transform", from: NSValue(caTransform3D: start),
                    to: NSValue(caTransform3D: CATransform3DIdentity))
                layer.add(scale, forKey: "hoverScale")
            } else {
                let scale = CABasicAnimation(keyPath: "transform")
                scale.fromValue = NSValue(
                    caTransform3D: layer.presentation()?.transform ?? CATransform3DIdentity)
                scale.toValue = NSValue(caTransform3D: Theme.Motion.scaled(layer, by: 0.985))
                scale.duration = HighlightMotion.exitDuration
                scale.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0, 0.68, 1)
                layer.add(scale, forKey: "hoverScale")
            }
        }
        CATransaction.commit()
    }

    /// A row crossed before its deferred fade begins still gets a soft, short-lived trace.
    /// This keeps rapid pointer sweeps continuous without animating scroll-driven hover changes
    private func animateBriefVisit() {
        guard let layer = highlightView.layer else { return }
        let current = layer.presentation()?.opacity ?? layer.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlightView.alphaValue = 0
        layer.removeAnimation(forKey: "hoverFade")
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [current, max(current, HighlightMotion.tracePeak), 0]
        animation.keyTimes = [0, 0.18, 1]
        animation.duration = HighlightMotion.traceDuration
        animation.timingFunctions = [
            CAMediaTimingFunction(controlPoints: 0.17, 0.82, 0.25, 1),
            CAMediaTimingFunction(controlPoints: 0.32, 0, 0.68, 1),
        ]
        layer.add(animation, forKey: "hoverFade")
        CATransaction.commit()
    }
}

private final class ClipboardThumbnailView: NSView {
    /// Covers a full-width preview on a 2× display, including wide screenshots.
    private static let imageMaxPixel = ImageThumbnail.rowMaxPixel

    private let symbolView = NSImageView()
    private var symbolWidthConstraint: NSLayoutConstraint!
    private var symbolHeightConstraint: NSLayoutConstraint!
    private struct State: Equatable {
        let id: ClipboardItem.ID
        let url: URL?
        var version: UInt64?
        let kind: ClipboardItem.Kind
        let hasImagePreview: Bool
        let isFileBacked: Bool
    }

    private var state: State?
    private var loadTask: Task<Void, Never>?
    private var displayedImage: NSImage?
    private var displayedFileIcon: NSImage?
    private var finishedLoading = false
    private var placeholderKind: ClipboardItem.Kind = .image

    deinit { loadTask?.cancel() }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        symbolView.wantsLayer = true
        symbolView.imageScaling = .scaleProportionallyDown
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(symbolView)
        symbolWidthConstraint = symbolView.widthAnchor.constraint(equalToConstant: 16)
        symbolHeightConstraint = symbolView.heightAnchor.constraint(equalToConstant: 16)

        NSLayoutConstraint.activate([
            symbolView.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbolView.centerYAnchor.constraint(equalTo: centerYAnchor),
            symbolWidthConstraint,
            symbolHeightConstraint,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static let kindSymbols: [ClipboardItem.Kind: NSImage] = {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        var map: [ClipboardItem.Kind: NSImage] = [:]
        for kind in [ClipboardItem.Kind.text, .markdown, .link, .path, .image, .file] {
            if let img = NSImage(systemSymbolName: kind.symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
            {
                img.isTemplate = true
                map[kind] = img
            }
        }
        return map
    }()

    private let imageLayer = CALayer()

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let scale = window?.backingScaleFactor ?? 2
        layer?.contentsScale = scale
        imageLayer.contentsScale = scale
        refreshAppearance()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        layer?.contentsScale = scale
        imageLayer.contentsScale = scale
        layoutImageLayer()
    }

    override func layout() {
        super.layout()
        layoutImageLayer()
    }

    private func layoutImageLayer() {
        guard let image = displayedImage, image.size.width > 0, image.size.height > 0,
            bounds.width > 0, bounds.height > 0
        else {
            imageLayer.isHidden = true
            return
        }
        if imageLayer.superlayer == nil {
            imageLayer.masksToBounds = true
            imageLayer.contentsGravity = .resizeAspectFill
            layer?.addSublayer(imageLayer)
        }
        let factor = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = NSSize(width: image.size.width * factor, height: image.size.height * factor)
        let destination = NSRect(
            x: bounds.minX, y: bounds.midY - size.height / 2,
            width: size.width, height: size.height)
        let radius = min(Theme.Radius.thumbnail, min(size.width, size.height) / 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.isHidden = false
        imageLayer.frame = destination
        imageLayer.cornerRadius = radius
        imageLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(0.04).cgColor
        imageLayer.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? image
        CATransaction.commit()
    }

    func configure(item: ClipboardItem, imageURL: URL?, store: ClipboardStore? = nil) {
        let sourceURL = imageURL ?? item.fileURLs.first
        let sourceVersion = sourceURL.map { ImageThumbnail.fileVersion(for: $0) }
        let nextState = State(
            id: item.id, url: sourceURL, version: sourceVersion, kind: item.kind,
            hasImagePreview: item.hasImagePreview, isFileBacked: item.isFileBacked)
        if state == nextState,
            finishedLoading || loadTask != nil
        { return }
        loadTask?.cancel()
        loadTask = nil
        state = nextState
        displayedImage = nil
        displayedFileIcon = nil
        finishedLoading = false

        switch item.kind {
        case .text, .markdown, .link, .path:
            showKind(item.kind)
            finishedLoading = true
        case .image, .file:
            showKind(item.hasImagePreview ? .image : .file)
            guard let sourceURL else {
                finishedLoading = true
                return
            }
            if !item.isFileBacked, let cached = ImageThumbnail.cached(sourceURL, maxPixel: Self.imageMaxPixel) {
                showImage(cached)
                finishedLoading = true
                return
            }
            let id = item.id
            loadTask = Task { @MainActor [weak self] in
                let access: FileAccessLease?
                if item.isFileBacked, let store {
                    access = await ClipboardFileAccess.acquire(item, store: store, interactive: false)
                } else { access = nil }
                defer { withExtendedLifetime(access) {} }
                if item.isFileBacked {
                    _ = await Task.detached(priority: .utility) { ImageThumbnail.refreshFile(at: sourceURL) }.value
                }
                guard !Task.isCancelled, let self, state?.id == id else { return }
                let version = ImageThumbnail.fileVersion(for: sourceURL)
                state?.version = version
                let image: NSImage?
                if item.hasImagePreview {
                    image = await ImageThumbnail.loadAsync(sourceURL, maxPixel: Self.imageMaxPixel)
                } else {
                    let available = await Task.detached(priority: .utility) {
                        ClipboardFileReference.availability(of: sourceURL) == .available
                    }.value
                    image = available ? await IconCache.loadAsync(forFile: sourceURL.path, version: version) : nil
                }
                guard !Task.isCancelled, state?.id == id,
                    state?.version == version,
                    version == ImageThumbnail.fileVersion(for: sourceURL) else { return }
                loadTask = nil
                finishedLoading = true
                guard let image else { return }
                if item.hasImagePreview { showImage(image) } else { showFileIcon(image) }
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        state = nil
        displayedImage = nil
        displayedFileIcon = nil
        finishedLoading = false
        showKind(.image)
    }

    func refreshAppearance() {
        if let displayedImage {
            showImage(displayedImage)
        } else if let displayedFileIcon {
            showFileIcon(displayedFileIcon)
        } else {
            showKind(placeholderKind)
        }
    }

    private func showKind(_ kind: ClipboardItem.Kind) {
        symbolWidthConstraint.constant = 16
        symbolHeightConstraint.constant = 16
        placeholderKind = kind
        displayedImage = nil
        displayedFileIcon = nil
        imageLayer.isHidden = true
        imageLayer.contents = nil
        layer?.cornerRadius = Theme.Radius.thumbnail
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        symbolView.isHidden = false
        symbolView.contentTintColor = .labelColor
        symbolView.image = Self.kindSymbols[kind]
    }

    private func showImage(_ image: NSImage) {
        displayedImage = image
        displayedFileIcon = nil
        symbolView.isHidden = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layoutImageLayer()
    }

    private func showFileIcon(_ image: NSImage) {
        symbolWidthConstraint.constant = Theme.Size.rowIcon
        symbolHeightConstraint.constant = Theme.Size.rowIcon
        displayedImage = nil
        displayedFileIcon = image
        imageLayer.isHidden = true
        imageLayer.contents = nil
        layer?.cornerRadius = Theme.Radius.thumbnail
        layer?.backgroundColor = NSColor.clear.cgColor
        symbolView.isHidden = false
        symbolView.contentTintColor = nil
        image.isTemplate = false
        symbolView.image = image
    }
}
