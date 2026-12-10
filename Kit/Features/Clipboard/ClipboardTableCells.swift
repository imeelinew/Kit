import AppKit
import ImageIO
import QuartzCore

/// Paste-style horizontal clipboard card item managed by `NSCollectionView`.
final class ClipboardCardItem: NSCollectionViewItem {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("ClipboardCardItem")

    let cardView = ClipboardCardView()

    override func loadView() {
        view = cardView
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cardView.prepareForReuse()
    }
}

/// Three-zone clipboard card: colored source/stack header with flush top-right app icon,
/// full-height rich content body, and floating bottom metadata capsule + Command-only circular index badge.
final class ClipboardCardView: NSView {
    private let shadowContainer = NSView()
    private let selectionRingView = SelectionRingView()
    private let holdProgressRingView = HoldProgressRingView()
    private let cardSurface = CardSurfaceView()

    // Zone 1: Header banner (with flush clipped top-right app icon, matching Paste)
    private let headerContainer = HeaderBannerView()
    private let headerTitleLabel = NSTextField(labelWithString: "")
    private let headerSubtitleLabel = NSTextField(labelWithString: "")
    private let headerIconView = NSImageView()

    // Zone 2: Full-bleed content body extending to card bottom
    private let bodyContainer = NSView()
    private let textBodyLabel = NSTextField(wrappingLabelWithString: "")
    private let imageBodyView = CardImageBodyView()
    private let linkBodyView = CardLinkBodyView()

    // Zone 3: Floating bottom centered metadata capsule, bottom-left stack badge & Command-only circular digit badge
    private let metaPillView = CardMetaPillView()
    private let stackBadgeView = CardStackBadgeView()
    private let indexCircleView = CardIndexCircleView()

    private var representedID: ClipboardItem.ID?
    private var cardIndex: Int = 0
    private var isSelectedCard = false
    private var isHoveredCard = false
    private var isCommandHeld = false
    private var isHoldingCard = false
    private var isImageCard = false

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setupHierarchy() {
        shadowContainer.wantsLayer = true
        shadowContainer.translatesAutoresizingMaskIntoConstraints = false

        selectionRingView.translatesAutoresizingMaskIntoConstraints = false
        selectionRingView.isHidden = true

        holdProgressRingView.translatesAutoresizingMaskIntoConstraints = false
        holdProgressRingView.isHidden = true

        cardSurface.translatesAutoresizingMaskIntoConstraints = false

        headerContainer.translatesAutoresizingMaskIntoConstraints = false

        headerTitleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        headerTitleLabel.textColor = .white
        headerTitleLabel.lineBreakMode = .byTruncatingTail
        headerTitleLabel.maximumNumberOfLines = 1
        headerTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        headerSubtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
        headerSubtitleLabel.textColor = NSColor.white.withAlphaComponent(0.84)
        headerSubtitleLabel.lineBreakMode = .byTruncatingTail
        headerSubtitleLabel.maximumNumberOfLines = 1
        headerSubtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerSubtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        headerIconView.imageScaling = .scaleProportionallyUpOrDown
        headerIconView.translatesAutoresizingMaskIntoConstraints = false

        headerContainer.addSubview(headerIconView)
        headerContainer.addSubview(headerTitleLabel)
        headerContainer.addSubview(headerSubtitleLabel)

        bodyContainer.wantsLayer = true
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false

        textBodyLabel.isEditable = false
        textBodyLabel.isSelectable = false
        textBodyLabel.drawsBackground = false
        textBodyLabel.isBezeled = false
        textBodyLabel.lineBreakMode = .byWordWrapping
        textBodyLabel.maximumNumberOfLines = 8
        textBodyLabel.cell?.wraps = true
        textBodyLabel.cell?.truncatesLastVisibleLine = true
        textBodyLabel.translatesAutoresizingMaskIntoConstraints = false
        textBodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textBodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        imageBodyView.translatesAutoresizingMaskIntoConstraints = false
        linkBodyView.translatesAutoresizingMaskIntoConstraints = false

        bodyContainer.addSubview(textBodyLabel)
        bodyContainer.addSubview(imageBodyView)
        bodyContainer.addSubview(linkBodyView)

        metaPillView.translatesAutoresizingMaskIntoConstraints = false
        stackBadgeView.translatesAutoresizingMaskIntoConstraints = false
        stackBadgeView.isHidden = true
        indexCircleView.translatesAutoresizingMaskIntoConstraints = false
        indexCircleView.alphaValue = 0

        cardSurface.addSubview(headerContainer)
        cardSurface.addSubview(bodyContainer)
        cardSurface.addSubview(metaPillView)
        cardSurface.addSubview(stackBadgeView)
        cardSurface.addSubview(indexCircleView)

        shadowContainer.addSubview(cardSurface)
        addSubview(shadowContainer)
        addSubview(selectionRingView)
        addSubview(holdProgressRingView)

        let pad = Theme.Size.cardOuterPadding
        let iconSize = Theme.Size.cardHeaderIcon

        NSLayoutConstraint.activate([
            shadowContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            shadowContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            shadowContainer.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            shadowContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),

            cardSurface.leadingAnchor.constraint(equalTo: shadowContainer.leadingAnchor),
            cardSurface.trailingAnchor.constraint(equalTo: shadowContainer.trailingAnchor),
            cardSurface.topAnchor.constraint(equalTo: shadowContainer.topAnchor),
            cardSurface.bottomAnchor.constraint(equalTo: shadowContainer.bottomAnchor),

            selectionRingView.leadingAnchor.constraint(equalTo: shadowContainer.leadingAnchor, constant: -2),
            selectionRingView.trailingAnchor.constraint(equalTo: shadowContainer.trailingAnchor, constant: 2),
            selectionRingView.topAnchor.constraint(equalTo: shadowContainer.topAnchor, constant: -2),
            selectionRingView.bottomAnchor.constraint(equalTo: shadowContainer.bottomAnchor, constant: 2),

            holdProgressRingView.leadingAnchor.constraint(equalTo: selectionRingView.leadingAnchor),
            holdProgressRingView.trailingAnchor.constraint(equalTo: selectionRingView.trailingAnchor),
            holdProgressRingView.topAnchor.constraint(equalTo: selectionRingView.topAnchor),
            holdProgressRingView.bottomAnchor.constraint(equalTo: selectionRingView.bottomAnchor),

            headerContainer.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor),
            headerContainer.topAnchor.constraint(equalTo: cardSurface.topAnchor),
            headerContainer.heightAnchor.constraint(equalToConstant: Theme.Size.cardHeaderHeight),

            // Oversized bleed-out top-right app icon (Paste style, clipped cleanly by header + card corner)
            headerIconView.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: 14),
            headerIconView.topAnchor.constraint(equalTo: headerContainer.topAnchor, constant: -12),
            headerIconView.widthAnchor.constraint(equalToConstant: iconSize),
            headerIconView.heightAnchor.constraint(equalToConstant: iconSize),

            headerTitleLabel.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 14),
            headerTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: headerIconView.leadingAnchor, constant: -4),
            headerTitleLabel.topAnchor.constraint(equalTo: headerContainer.topAnchor, constant: 10),

            headerSubtitleLabel.leadingAnchor.constraint(equalTo: headerTitleLabel.leadingAnchor),
            headerSubtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: headerIconView.leadingAnchor, constant: -4),
            headerSubtitleLabel.topAnchor.constraint(equalTo: headerTitleLabel.bottomAnchor, constant: 2),

            bodyContainer.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor),
            bodyContainer.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor),
            bodyContainer.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            bodyContainer.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor),

            textBodyLabel.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 10),
            textBodyLabel.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -10),
            textBodyLabel.topAnchor.constraint(equalTo: bodyContainer.topAnchor, constant: 8),
            textBodyLabel.bottomAnchor.constraint(lessThanOrEqualTo: bodyContainer.bottomAnchor, constant: -32),

            imageBodyView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            imageBodyView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            imageBodyView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            imageBodyView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),

            linkBodyView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            linkBodyView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            linkBodyView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            linkBodyView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),

            // Perfectly centered bottom metadata capsule/label (independent of left stack dot & right Command circle)
            metaPillView.centerXAnchor.constraint(equalTo: cardSurface.centerXAnchor),
            metaPillView.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor, constant: -10),
            metaPillView.widthAnchor.constraint(lessThanOrEqualTo: cardSurface.widthAnchor, constant: -76),

            // Bottom-left stack membership dot / star (shown in Clipboard tab when assigned to a Stack)
            stackBadgeView.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor, constant: 10),
            stackBadgeView.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor, constant: -10),
            stackBadgeView.widthAnchor.constraint(equalToConstant: 20),
            stackBadgeView.heightAnchor.constraint(equalToConstant: 20),

            // Independent circular digit badge anchored at bottom-right
            indexCircleView.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor, constant: -10),
            indexCircleView.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor, constant: -10),
            indexCircleView.widthAnchor.constraint(equalToConstant: 22),
            indexCircleView.heightAnchor.constraint(equalToConstant: 22),
        ])

        updateShadow()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        representedID = nil
        cardIndex = 0
        isSelectedCard = false
        isHoveredCard = false
        isCommandHeld = false
        isImageCard = false
        resetHoldImmediately()
        selectionRingView.isHidden = true
        metaPillView.isHidden = false
        stackBadgeView.isHidden = true
        indexCircleView.alphaValue = 0
        imageBodyView.prepareForReuse()
        linkBodyView.prepareForReuse()
        headerIconView.image = nil
        updateShadow()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        cardSurface.needsDisplay = true
        selectionRingView.needsDisplay = true
        metaPillView.needsDisplay = true
        indexCircleView.needsDisplay = true
        updateShadow()
    }

    func configure(
        item: ClipboardItem,
        index: Int,
        stackColor: ClipboardStackColor?,
        selected: Bool,
        hovered: Bool,
        commandHeld: Bool,
        query: String,
        imageURL: URL?,
        locale: Locale,
        store: ClipboardStore?
    ) {
        representedID = item.id
        cardIndex = index
        isSelectedCard = selected
        isHoveredCard = hovered
        isCommandHeld = commandHeld
        isImageCard = item.hasImagePreview
        selectionRingView.isHidden = !selected
        cardSurface.isSelectedCard = selected
        cardSurface.needsDisplay = true
        updateShadow()

        updateStackMembership(
            stack: stackColor == nil ? store?.stack(for: item.id) : nil,
            isImage: item.hasImagePreview,
            animated: false)

        // Header color: Stack accent color in a Stack tab, or source App brand color in Clipboard tab
        let headerColor = stackColor?.nsColor ?? IconCache.accentColor(forBundleIdentifier: item.sourceBundleID)
        headerContainer.bannerColor = headerColor

        // Header title + relative timestamp
        if let custom = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            headerTitleLabel.stringValue = custom
        } else {
            headerTitleLabel.stringValue = AppLocalization.string(item.typeLabel, locale: locale)
        }
        headerSubtitleLabel.stringValue = Self.relativeTimestamp(for: item.lastCopiedAt, locale: locale)

        // Oversized source app icon bleeding cleanly past the top-right header corner
        if let bundleID = item.sourceBundleID,
            let appIcon = IconCache.appIcon(forBundleIdentifier: bundleID, size: 96)
        {
            headerIconView.image = appIcon
            headerIconView.isHidden = false
        } else {
            let symbol = NSImage(systemSymbolName: item.kind.symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 24, weight: .medium)
                    .applying(.init(hierarchicalColor: .white.withAlphaComponent(0.88))))
            headerIconView.image = symbol
            headerIconView.isHidden = symbol == nil
        }

        updateIndexBadge(index: index, commandHeld: commandHeld, animated: false)

        // Content body & bottom metadata (capsule only over images; plain centered text on white cards)
        textBodyLabel.isHidden = true
        imageBodyView.isHidden = true
        linkBodyView.isHidden = true

        if item.hasImagePreview {
            metaPillView.isHidden = false
            imageBodyView.isHidden = false
            metaPillView.configure(text: AppLocalization.string(item.typeLabel, locale: locale), showCapsule: true)
            imageBodyView.configure(item: item, imageURL: imageURL, store: store) { [weak self] sizeText in
                guard let self, self.representedID == item.id, let sizeText else { return }
                self.metaPillView.configure(text: sizeText, showCapsule: true)
            }
        } else if item.kind == .link, let raw = item.text?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        {
            linkBodyView.isHidden = false
            linkBodyView.configure(
                rawURL: raw,
                accentColor: headerColor,
                query: query,
                onFooterChange: { [weak self] footerText in
                    guard let self, self.representedID == item.id else { return }
                    if let footerText, !footerText.isEmpty {
                        self.metaPillView.isHidden = false
                        self.metaPillView.configure(text: footerText, showCapsule: false)
                    } else {
                        self.metaPillView.isHidden = true
                    }
                }
            )
        } else {
            metaPillView.isHidden = false
            textBodyLabel.isHidden = false
            let source = item.text ?? ""
            textBodyLabel.attributedStringValue = Self.formattedTextPreview(
                source, kind: item.kind, query: query)
            metaPillView.configure(
                text: String(
                    format: AppLocalization.string("%lld Characters", locale: locale),
                    Int64(source.count)),
                showCapsule: false)
        }
    }

    func updateIndexBadge(index: Int, commandHeld: Bool, animated: Bool) {
        cardIndex = index
        isCommandHeld = commandHeld
        let visible = commandHeld && index < 9
        if index < 9 {
            indexCircleView.configure(number: index + 1)
        }
        let targetAlpha: CGFloat = visible ? 1 : 0
        guard abs(indexCircleView.alphaValue - targetAlpha) > 0.01 else { return }
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                indexCircleView.animator().alphaValue = targetAlpha
            }, completionHandler: nil)
        } else {
            indexCircleView.alphaValue = targetAlpha
        }
    }

    func setSelected(_ selected: Bool) {
        guard isSelectedCard != selected else { return }
        isSelectedCard = selected
        selectionRingView.isHidden = !selected
        cardSurface.isSelectedCard = selected
        cardSurface.needsDisplay = true
        updateShadow()
    }

    func setHovered(_ hovered: Bool) {
        isHoveredCard = hovered
    }

    func beginHoldProgress(duration: TimeInterval) {
        isHoldingCard = true
        holdProgressRingView.start(duration: duration)
        animateHoldScale(to: 0.985, duration: 0.14)
    }

    func cancelHoldProgress() {
        guard isHoldingCard else { return }
        isHoldingCard = false
        holdProgressRingView.cancel()
        animateHoldScale(to: 1.0, duration: 0.14)
    }

    func completeHoldProgress() {
        guard isHoldingCard else { return }
        isHoldingCard = false
        holdProgressRingView.finish()
        animateHoldScale(to: 1.0, duration: 0.10)
    }

    func updateStackMembership(stack: ClipboardStack?, isImage: Bool? = nil, animated: Bool) {
        let onImage = isImage ?? isImageCard
        stackBadgeView.configure(stack: stack, overImage: onImage, animated: animated)
    }

    func flashPasteConfirmation() {
        holdProgressRingView.flashFullRing()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let targets: [NSView] = [shadowContainer, selectionRingView, holdProgressRingView]
        for view in targets {
            guard let layer = view.layer else { continue }
            let anim = CAKeyframeAnimation(keyPath: "transform")
            anim.values = [
                NSValue(caTransform3D: CATransform3DIdentity),
                NSValue(caTransform3D: Theme.Motion.scaled(layer, by: 0.976)),
                NSValue(caTransform3D: CATransform3DIdentity),
            ]
            anim.keyTimes = [0, 0.35, 1.0]
            anim.timingFunctions = [
                CAMediaTimingFunction(controlPoints: 0.2, 0, 0.2, 1),
                CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1),
            ]
            anim.duration = 0.26
            layer.add(anim, forKey: "kitPastePulse")
        }
    }

    func snapshotImage() -> NSImage? {
        layoutSubtreeIfNeeded()
        let bounds = cardSurface.bounds
        guard bounds.width > 1, bounds.height > 1,
            let rep = cardSurface.bitmapImageRepForCachingDisplay(in: bounds)
        else { return nil }
        cardSurface.cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }

    func cardSurfaceFrame(in targetView: NSView?) -> CGRect {
        let rect = cardSurface.convert(cardSurface.bounds, to: targetView)
        guard let targetView else { return rect }
        if targetView.isFlipped { return rect }
        return CGRect(
            x: rect.minX,
            y: targetView.bounds.height - rect.maxY,
            width: rect.width,
            height: rect.height)
    }

    private func resetHoldImmediately() {
        isHoldingCard = false
        holdProgressRingView.resetImmediately()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in [shadowContainer, selectionRingView, holdProgressRingView] {
            view.layer?.removeAnimation(forKey: "kitHoldScale")
            view.layer?.transform = CATransform3DIdentity
        }
        CATransaction.commit()
    }

    private func animateHoldScale(to scale: CGFloat, duration: TimeInterval) {
        let targets: [NSView] = [shadowContainer, selectionRingView, holdProgressRingView]
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for view in targets {
            guard let layer = view.layer else { continue }
            let target = scale == 1 ? CATransform3DIdentity : Theme.Motion.scaled(layer, by: scale)
            if reduceMotion {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.removeAnimation(forKey: "kitHoldScale")
                layer.transform = target
                CATransaction.commit()
                continue
            }
            let from = layer.presentation()?.transform ?? layer.transform
            let anim = CABasicAnimation(keyPath: "transform")
            anim.fromValue = NSValue(caTransform3D: from)
            anim.toValue = NSValue(caTransform3D: target)
            anim.duration = duration
            anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.0, 0.2, 1.0)
            layer.transform = target
            layer.add(anim, forKey: "kitHoldScale")
        }
    }

    func refreshThumbnail(item: ClipboardItem, imageURL: URL?, store: ClipboardStore?) {
        guard representedID == item.id, item.hasImagePreview else { return }
        imageBodyView.configure(item: item, imageURL: imageURL, store: store) { [weak self] sizeText in
            guard let self, self.representedID == item.id, let sizeText else { return }
            self.metaPillView.configure(text: sizeText, showCapsule: true)
        }
    }

    private func updateShadow() {
        guard let layer = shadowContainer.layer else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer.shadowColor = NSColor.black.cgColor
        if isSelectedCard {
            layer.shadowOpacity = isDark ? 0.36 : 0.16
            layer.shadowRadius = 10
            layer.shadowOffset = CGSize(width: 0, height: -3)
        } else {
            layer.shadowOpacity = isDark ? 0.22 : 0.08
            layer.shadowRadius = 6
            layer.shadowOffset = CGSize(width: 0, height: -2)
        }
    }

    private static func formattedTextPreview(
        _ raw: String, kind: ClipboardItem.Kind, query: String
    ) -> NSAttributedString {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = String(trimmed.prefix(560))
        let isMono = kind == .path
        let font: NSFont = isMono
            ? .monospacedSystemFont(ofSize: 12, weight: .regular)
            : .systemFont(ofSize: 12.5, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.22
        paragraph.lineBreakMode = .byWordWrapping
        let attributed = NSMutableAttributedString(
            string: preview,
            attributes: [
                .font: font,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ])
        SearchHighlight.apply(to: attributed, query: query)
        NerdSymbolsFont.applyFallback(to: attributed, baseFont: font)
        return attributed
    }

    private static func relativeTimestamp(for date: Date, locale: Locale) -> String {
        let elapsed = Date().timeIntervalSince(date)
        if elapsed < 10 {
            return locale.identifier.hasPrefix("zh") ? "刚刚" : "Just now"
        }
        if elapsed < 86_400 * 7 {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = locale
            formatter.unitsStyle = .full
            return formatter.localizedString(for: date, relativeTo: Date())
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

// MARK: - Card Surface & Chrome Subviews

private final class CardSurfaceView: NSView {
    var isSelectedCard = false
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        guard let layer else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = Theme.Radius.card
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.backgroundColor = (isDark
            ? NSColor(srgbRed: 0.15, green: 0.15, blue: 0.17, alpha: 0.96)
            : NSColor.white).cgColor
        layer.borderWidth = isSelectedCard ? 0 : 0.5
        layer.borderColor = (isDark
            ? NSColor.white.withAlphaComponent(0.12)
            : NSColor.black.withAlphaComponent(0.08)).cgColor
        CATransaction.commit()
    }
}

private final class SelectionRingView: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = Theme.Radius.card + 2
        layer.cornerCurve = .continuous
        layer.backgroundColor = NSColor.clear.cgColor
        layer.borderWidth = Theme.Size.cardSelectionStroke
        layer.borderColor = Theme.Colors.cardSelectionRing.cgColor
        CATransaction.commit()
    }
}

/// Clockwise rounded-rectangle confirmation ring drawn cleanly over the steady blue selection
/// border while holding a card to paste (never hides the selection ring, eliminating blink).
private final class HoldProgressRingView: NSView {
    private static let confirmColor = NSColor(srgbRed: 0.16, green: 0.80, blue: 0.38, alpha: 1)
    private let progressLayer = CAShapeLayer()

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        guard let layer else { return }

        let strokeWidth: CGFloat = Theme.Size.cardSelectionStroke + 0.5
        progressLayer.fillColor = nil
        progressLayer.strokeColor = Self.confirmColor.cgColor
        progressLayer.lineWidth = strokeWidth
        progressLayer.lineCap = .round
        progressLayer.strokeStart = 0
        progressLayer.strokeEnd = 0
        progressLayer.shadowColor = Self.confirmColor.cgColor
        progressLayer.shadowOpacity = 0.38
        progressLayer.shadowRadius = 4
        progressLayer.shadowOffset = .zero

        layer.addSublayer(progressLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let path = Self.clockwiseRoundedRectPath(
            in: bounds,
            cornerRadius: Theme.Radius.card + 2,
            lineWidth: Theme.Size.cardSelectionStroke)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progressLayer.frame = bounds
        progressLayer.path = path
        CATransaction.commit()
    }

    func start(duration: TimeInterval) {
        layoutSubtreeIfNeeded()
        isHidden = false
        alphaValue = 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.removeAllAnimations()
        layer?.opacity = 1
        progressLayer.removeAllAnimations()
        progressLayer.strokeEnd = 0
        CATransaction.commit()

        let anim = CABasicAnimation(keyPath: "strokeEnd")
        anim.fromValue = 0.0
        anim.toValue = 1.0
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.0, 0.25, 1.0)
        progressLayer.strokeEnd = 1
        progressLayer.add(anim, forKey: "kitHoldProgress")
    }

    func cancel() {
        let currentStroke = progressLayer.presentation()?.strokeEnd ?? progressLayer.strokeEnd
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progressLayer.removeAllAnimations()
        progressLayer.strokeEnd = currentStroke
        CATransaction.commit()

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.alphaValue < 0.05 else { return }
                self.resetImmediately()
            }
        })
    }

    func finish() {
        resetImmediately()
    }

    func flashFullRing() {
        layoutSubtreeIfNeeded()
        isHidden = false
        alphaValue = 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.removeAllAnimations()
        layer?.opacity = 1
        progressLayer.removeAllAnimations()
        progressLayer.strokeEnd = 1
        CATransaction.commit()

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.22 : 0.42
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1.0)
            self.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.alphaValue < 0.05 else { return }
                self.resetImmediately()
            }
        })
    }

    func resetImmediately() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.removeAllAnimations()
        progressLayer.removeAllAnimations()
        progressLayer.strokeEnd = 0
        layer?.opacity = 1
        CATransaction.commit()
        alphaValue = 1
        isHidden = true
    }

    /// Traces a continuous rounded rectangle clockwise starting from 12 o'clock (top center)
    /// in flipped AppKit coordinates (`y` grows downward).
    private static func clockwiseRoundedRectPath(
        in bounds: CGRect, cornerRadius: CGFloat, lineWidth: CGFloat
    ) -> CGPath {
        let r = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        guard r.width > 0, r.height > 0 else { return CGPath(rect: .zero, transform: nil) }
        let cr = min(max(0, cornerRadius - lineWidth / 2), min(r.width, r.height) / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: r.midX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX - cr, y: r.minY))
        path.addArc(
            center: CGPoint(x: r.maxX - cr, y: r.minY + cr),
            radius: cr, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - cr))
        path.addArc(
            center: CGPoint(x: r.maxX - cr, y: r.maxY - cr),
            radius: cr, startAngle: 0, endAngle: .pi / 2, clockwise: false)
        path.addLine(to: CGPoint(x: r.minX + cr, y: r.maxY))
        path.addArc(
            center: CGPoint(x: r.minX + cr, y: r.maxY - cr),
            radius: cr, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + cr))
        path.addArc(
            center: CGPoint(x: r.minX + cr, y: r.minY + cr),
            radius: cr, startAngle: .pi, endAngle: 3 * .pi / 2, clockwise: false)
        path.closeSubpath()
        return path
    }
}

private final class InstantGradientLayer: CAGradientLayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

private final class HeaderBannerView: NSView {
    private let gradientLayer = InstantGradientLayer()

    var bannerColor: NSColor = NSColor(srgbRed: 0.36, green: 0.42, blue: 0.50, alpha: 1) {
        didSet { updateColors() }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.addSublayer(gradientLayer)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        CATransaction.commit()
    }

    private func updateColors() {
        let base = bannerColor.usingColorSpace(.sRGB) ?? bannerColor
        let top = base.blended(withFraction: 0.10, of: .white) ?? base
        let bottom = base
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = base.cgColor
        gradientLayer.colors = [top.cgColor, bottom.cgColor]
        CATransaction.commit()
    }
}

/// Bottom metadata label: displays a frosted capsule over image cards, or clean plain text on white cards.
private final class CardMetaPillView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var showsCapsule = false

    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(text: String, showCapsule: Bool) {
        label.stringValue = text
        if showsCapsule != showCapsule {
            showsCapsule = showCapsule
            needsDisplay = true
        }
    }

    override func updateLayer() {
        guard let layer else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if showsCapsule {
            layer.cornerRadius = 11
            layer.cornerCurve = .continuous
            layer.backgroundColor = (isDark
                ? NSColor(white: 0.22, alpha: 0.90)
                : NSColor(white: 0.92, alpha: 0.92)).cgColor
        } else {
            layer.cornerRadius = 0
            layer.backgroundColor = NSColor.clear.cgColor
        }
        CATransaction.commit()
    }
}

/// Circular pure-digit quick-paste badge (`1`–`9`), revealed only while Command is held.
private final class CardIndexCircleView: NSView {
    private let label = NSTextField(labelWithString: "")

    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        label.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(number: Int) {
        label.stringValue = "\(number)"
    }

    override func updateLayer() {
        guard let layer else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = 11
        layer.backgroundColor = (isDark
            ? NSColor(white: 0.26, alpha: 0.94)
            : NSColor(white: 0.91, alpha: 0.95)).cgColor
        CATransaction.commit()
    }
}

// MARK: - Image Body (Checkerboard placeholder + crisp aspect-fit, never blurred/cropped)

private final class CardImageBodyView: NSView {
    private static let pixelSizeCache: NSCache<NSURL, NSValue> = {
        let cache = NSCache<NSURL, NSValue>()
        cache.countLimit = 512
        return cache
    }()

    private static let lightCheckerboard = makeCheckerboard(light: 0.96, dark: 0.89)
    private static let darkCheckerboard = makeCheckerboard(light: 0.20, dark: 0.16)

    private let imageLayer = CALayer()
    private let fallbackSymbol = NSImageView()
    private var loadTask: Task<Void, Never>?
    private var currentURL: URL?
    private var currentImageSize: CGSize = .zero

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.masksToBounds = true
        layer?.addSublayer(imageLayer)

        fallbackSymbol.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 28, weight: .regular))
        fallbackSymbol.contentTintColor = .tertiaryLabelColor
        fallbackSymbol.translatesAutoresizingMaskIntoConstraints = false
        fallbackSymbol.isHidden = true
        addSubview(fallbackSymbol)
        NSLayoutConstraint.activate([
            fallbackSymbol.centerXAnchor.constraint(equalTo: centerXAnchor),
            fallbackSymbol.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        updateCheckerboard()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        updateImageLayerFrame()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateCheckerboard()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        currentURL = nil
        currentImageSize = .zero
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = nil
        CATransaction.commit()
        fallbackSymbol.isHidden = true
    }

    func configure(
        item: ClipboardItem, imageURL: URL?, store: ClipboardStore?,
        onDimensions: ((String?) -> Void)?
    ) {
        guard let imageURL else {
            prepareForReuse()
            fallbackSymbol.isHidden = false
            return
        }

        if let cachedSize = Self.pixelSizeCache.object(forKey: imageURL as NSURL)?.sizeValue {
            onDimensions?(Self.formatPixelSize(cachedSize))
        }

        if currentURL == imageURL, imageLayer.contents != nil {
            return
        }
        loadTask?.cancel()
        currentURL = imageURL
        fallbackSymbol.isHidden = true

        let needsDimensions = Self.pixelSizeCache.object(forKey: imageURL as NSURL) == nil
        let cachedImage = ImageThumbnail.cached(imageURL, maxPixel: ImageThumbnail.rowMaxPixel)
        if let cachedImage {
            setImage(cachedImage)
            if !needsDimensions { return }
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            imageLayer.contents = nil
            CATransaction.commit()
        }

        let expectedURL = imageURL
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            async let pixelSizeResult: CGSize? = needsDimensions
                ? Task.detached(priority: .utility) { Self.readPixelSize(at: expectedURL) }.value
                : nil
            let loaded: NSImage?
            if let cachedImage {
                loaded = cachedImage
            } else {
                loaded = await ImageThumbnail.loadAsync(
                    expectedURL, maxPixel: ImageThumbnail.rowMaxPixel, priority: .visibleRow)
            }
            let pixelSize = await pixelSizeResult
            guard !Task.isCancelled, self.currentURL == expectedURL else { return }
            if let pixelSize {
                Self.pixelSizeCache.setObject(NSValue(size: pixelSize), forKey: expectedURL as NSURL)
                onDimensions?(Self.formatPixelSize(pixelSize))
            }
            if let loaded {
                self.setImage(loaded)
                self.fallbackSymbol.isHidden = true
            } else {
                self.fallbackSymbol.isHidden = false
            }
        }
    }

    private func setImage(_ image: NSImage) {
        let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        currentImageSize = cgImage.map { CGSize(width: $0.width, height: $0.height) } ?? image.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = cgImage ?? image
        CATransaction.commit()
        updateImageLayerFrame()
    }

    private func updateImageLayerFrame() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guard currentImageSize.width > 0, currentImageSize.height > 0, !bounds.isEmpty else {
            imageLayer.frame = bounds
            CATransaction.commit()
            return
        }
        // Keep tiny images crisp at 1x/Retina without upscaling them blurry, while scaling
        // larger images down cleanly via aspect-fit over the checkerboard background.
        let scaleFactor = window?.backingScaleFactor ?? 2
        let naturalW = currentImageSize.width / scaleFactor
        let naturalH = currentImageSize.height / scaleFactor
        let fitScale = min(1, bounds.width / max(naturalW, 1), bounds.height / max(naturalH, 1))
        let displayW = (naturalW * fitScale).rounded()
        let displayH = (naturalH * fitScale).rounded()
        imageLayer.frame = CGRect(
            x: ((bounds.width - displayW) / 2).rounded(),
            y: ((bounds.height - displayH) / 2).rounded(),
            width: max(1, displayW),
            height: max(1, displayH))
        CATransaction.commit()
    }

    private func updateCheckerboard() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let pattern = isDark ? Self.darkCheckerboard : Self.lightCheckerboard
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = NSColor(patternImage: pattern).cgColor
        CATransaction.commit()
    }

    private static func makeCheckerboard(light: CGFloat, dark: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            NSColor(white: light, alpha: 1).setFill()
            NSBezierPath.fill(NSRect(x: 0, y: 0, width: 16, height: 16))
            NSColor(white: dark, alpha: 1).setFill()
            NSBezierPath.fill(NSRect(x: 0, y: 0, width: 8, height: 8))
            NSBezierPath.fill(NSRect(x: 8, y: 8, width: 8, height: 8))
            return true
        }
    }

    nonisolated private static func readPixelSize(at url: URL) -> CGSize? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? CGFloat,
            let height = props[kCGImagePropertyPixelHeight] as? CGFloat,
            width > 0, height > 0
        else { return nil }
        return CGSize(width: width, height: height)
    }

    private static func formatPixelSize(_ size: CGSize) -> String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }
}

// MARK: - Link Body (Async OpenGraph banner / website favicon + real page title)

private final class CardLinkBodyView: NSView {
    private let heroView = LinkHeroBackdropView()
    private let heroImageView = NSImageView()
    private let heroDivider = NSView()
    private let tileView = LinkHeroTileView()
    private let tileIconView = NSImageView()
    private let monogramLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let urlLabel = NSTextField(labelWithString: "")

    private var representedURL: String?
    private var fetchTask: Task<Void, Never>?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        heroView.translatesAutoresizingMaskIntoConstraints = false
        heroView.wantsLayer = true
        heroView.layer?.masksToBounds = true

        heroImageView.imageScaling = .scaleAxesIndependently
        heroImageView.wantsLayer = true
        heroImageView.layer?.contentsGravity = .resizeAspectFill
        heroImageView.layer?.masksToBounds = true
        heroImageView.isHidden = true
        heroImageView.translatesAutoresizingMaskIntoConstraints = false

        heroDivider.wantsLayer = true
        heroDivider.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        heroDivider.translatesAutoresizingMaskIntoConstraints = false

        tileView.translatesAutoresizingMaskIntoConstraints = false

        tileIconView.imageScaling = .scaleProportionallyUpOrDown
        tileIconView.wantsLayer = true
        tileIconView.layer?.cornerRadius = 6
        tileIconView.layer?.cornerCurve = .continuous
        tileIconView.layer?.masksToBounds = true
        tileIconView.translatesAutoresizingMaskIntoConstraints = false

        monogramLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        monogramLabel.textColor = NSColor.white.withAlphaComponent(0.95)
        monogramLabel.alignment = .center
        monogramLabel.isHidden = true
        monogramLabel.translatesAutoresizingMaskIntoConstraints = false

        tileView.addSubview(tileIconView)
        tileView.addSubview(monogramLabel)
        heroView.addSubview(tileView)
        heroView.addSubview(heroImageView)

        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.maximumNumberOfLines = 2
        titleLabel.cell?.wraps = true
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        urlLabel.font = .systemFont(ofSize: 11, weight: .regular)
        urlLabel.textColor = .secondaryLabelColor
        urlLabel.lineBreakMode = .byTruncatingTail
        urlLabel.maximumNumberOfLines = 1
        urlLabel.isHidden = true
        urlLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(heroView)
        addSubview(heroDivider)
        addSubview(titleLabel)
        addSubview(urlLabel)

        NSLayoutConstraint.activate([
            heroView.leadingAnchor.constraint(equalTo: leadingAnchor),
            heroView.trailingAnchor.constraint(equalTo: trailingAnchor),
            heroView.topAnchor.constraint(equalTo: topAnchor),
            heroView.heightAnchor.constraint(equalToConstant: 96),

            heroImageView.leadingAnchor.constraint(equalTo: heroView.leadingAnchor),
            heroImageView.trailingAnchor.constraint(equalTo: heroView.trailingAnchor),
            heroImageView.topAnchor.constraint(equalTo: heroView.topAnchor),
            heroImageView.bottomAnchor.constraint(equalTo: heroView.bottomAnchor),

            heroDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            heroDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            heroDivider.topAnchor.constraint(equalTo: heroView.bottomAnchor),
            heroDivider.heightAnchor.constraint(equalToConstant: 0.5),

            tileView.centerXAnchor.constraint(equalTo: heroView.centerXAnchor),
            tileView.centerYAnchor.constraint(equalTo: heroView.centerYAnchor),
            tileView.widthAnchor.constraint(equalToConstant: 46),
            tileView.heightAnchor.constraint(equalToConstant: 46),

            tileIconView.centerXAnchor.constraint(equalTo: tileView.centerXAnchor),
            tileIconView.centerYAnchor.constraint(equalTo: tileView.centerYAnchor),
            tileIconView.widthAnchor.constraint(equalToConstant: 28),
            tileIconView.heightAnchor.constraint(equalToConstant: 28),

            monogramLabel.centerXAnchor.constraint(equalTo: tileView.centerXAnchor),
            monogramLabel.centerYAnchor.constraint(equalTo: tileView.centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            titleLabel.topAnchor.constraint(equalTo: heroDivider.bottomAnchor, constant: 9),

            urlLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            urlLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            urlLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        fetchTask?.cancel()
        fetchTask = nil
        representedURL = nil
        tileIconView.image = nil
        heroImageView.layer?.contents = nil
        heroImageView.isHidden = true
        tileView.isHidden = false
        monogramLabel.isHidden = true
    }

    func configure(
        rawURL: String, accentColor: NSColor, query: String,
        onFooterChange: @escaping (String?) -> Void
    ) {
        fetchTask?.cancel()
        fetchTask = nil
        representedURL = rawURL
        heroView.accentColor = accentColor

        let parsed = URL(string: rawURL)
        let host: String = {
            guard let h = parsed?.host, !h.isEmpty else { return "" }
            let clean = h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
            if let port = parsed?.port { return "\(clean):\(port)" }
            return clean
        }()
        let rawPath = parsed?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        let decodedPath = rawPath.removingPercentEncoding ?? rawPath
        let cleanDisplay = rawURL
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if let cached = LinkMetadataCache.cached(for: rawURL) {
            apply(
                metadata: cached, host: host, path: decodedPath, cleanDisplay: cleanDisplay,
                query: query, onFooterChange: onFooterChange)
            return
        }

        apply(
            metadata: nil, host: host, path: decodedPath, cleanDisplay: cleanDisplay,
            query: query, onFooterChange: onFooterChange)

        fetchTask = Task { [weak self] in
            let loaded = await LinkMetadataCache.load(for: rawURL)
            guard !Task.isCancelled, let self, self.representedURL == rawURL else { return }
            self.apply(
                metadata: loaded, host: host, path: decodedPath, cleanDisplay: cleanDisplay,
                query: query, onFooterChange: onFooterChange)
        }
    }

    private func apply(
        metadata: LinkPreviewMetadata?, host: String, path: String, cleanDisplay: String,
        query: String, onFooterChange: (String?) -> Void
    ) {
        let fetchedTitle = metadata?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasDistinctTitle: Bool = {
            guard let t = fetchedTitle, !t.isEmpty else { return false }
            return t.caseInsensitiveCompare(host) != .orderedSame
                && t.caseInsensitiveCompare(cleanDisplay) != .orderedSame
        }()

        let titleFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        let urlFont = NSFont.systemFont(ofSize: 11, weight: .regular)

        if hasDistinctTitle, let title = fetchedTitle {
            // Real webpage title in body; domain cleanly in bottom footer; optional path on line 2.
            titleLabel.attributedStringValue = SearchHighlight.nsAttributed(
                title, query: query, font: titleFont, foreground: .labelColor)
            if !path.isEmpty {
                urlLabel.attributedStringValue = SearchHighlight.nsAttributed(
                    "/\(path)", query: query, font: urlFont, foreground: .secondaryLabelColor)
                urlLabel.isHidden = false
            } else {
                urlLabel.isHidden = true
            }
            onFooterChange(host.isEmpty ? nil : host)
        } else if !path.isEmpty {
            // No page title yet, but URL has a meaningful path -> path in body, host in bottom footer.
            titleLabel.attributedStringValue = SearchHighlight.nsAttributed(
                "/\(path)", query: query, font: titleFont, foreground: .labelColor)
            urlLabel.isHidden = true
            onFooterChange(host.isEmpty ? nil : host)
        } else {
            // Bare domain only -> display once cleanly in body; omit redundant subtitle & footer.
            let display = host.isEmpty ? cleanDisplay : host
            titleLabel.attributedStringValue = SearchHighlight.nsAttributed(
                display, query: query, font: titleFont, foreground: .labelColor)
            urlLabel.isHidden = true
            onFooterChange(nil)
        }

        if let hero = metadata?.heroImage,
            let cg = hero.cgImage(forProposedRect: nil, context: nil, hints: nil)
        {
            heroImageView.layer?.contents = cg
            heroImageView.isHidden = false
            tileView.isHidden = true
            return
        }

        heroImageView.layer?.contents = nil
        heroImageView.isHidden = true
        tileView.isHidden = false

        if let favicon = metadata?.favicon {
            tileIconView.image = favicon
            tileIconView.isHidden = false
            monogramLabel.isHidden = true
        } else if let initial = host.first(where: { $0.isLetter }) {
            tileIconView.image = nil
            tileIconView.isHidden = true
            monogramLabel.stringValue = String(initial).uppercased()
            monogramLabel.isHidden = false
        } else {
            tileIconView.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 20, weight: .medium)
                    .applying(.init(hierarchicalColor: .white)))
            tileIconView.isHidden = false
            monogramLabel.isHidden = true
        }
    }
}

private final class LinkHeroBackdropView: NSView {
    private let gradientLayer = InstantGradientLayer()

    var accentColor: NSColor = NSColor(srgbRed: 0.93, green: 0.29, blue: 0.24, alpha: 1) {
        didSet { updateColors() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        gradientLayer.startPoint = CGPoint(x: 0, y: 0)
        gradientLayer.endPoint = CGPoint(x: 1, y: 1)
        layer?.addSublayer(gradientLayer)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let base = accentColor.usingColorSpace(.sRGB) ?? accentColor
        let warm = NSColor(srgbRed: 0.96, green: 0.85, blue: 0.76, alpha: 1)
        let c1 = isDark
            ? base.withAlphaComponent(0.28)
            : (base.blended(withFraction: 0.72, of: warm) ?? base.withAlphaComponent(0.20))
        let c2 = isDark
            ? base.withAlphaComponent(0.42)
            : (base.blended(withFraction: 0.56, of: .white) ?? base.withAlphaComponent(0.32))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.colors = [c1.cgColor, c2.cgColor]
        CATransaction.commit()
    }
}

private final class LinkHeroTileView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.backgroundColor = NSColor.white.withAlphaComponent(0.26).cgColor
        layer.borderWidth = 1
        layer.borderColor = NSColor.white.withAlphaComponent(0.38).cgColor
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.14
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: -2)
        CATransaction.commit()
    }
}

/// Restrained bottom-left membership indicator shown on cards in the all-history Clipboard tab
/// whenever an entry belongs to Favorites (amber star) or a custom Stack (colored dot).
private final class CardStackBadgeView: NSView {
    private let backingView = NSView()
    private let dotView = NSView()
    private let starView = NSImageView()
    private var currentStackID: ClipboardStack.ID?
    private var currentColor: NSColor?
    private var isFavorites = false
    private var isOverImage = false

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        backingView.wantsLayer = true
        backingView.translatesAutoresizingMaskIntoConstraints = false
        backingView.layer?.cornerRadius = 10

        dotView.wantsLayer = true
        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.layer?.cornerRadius = 4.75

        starView.imageScaling = .scaleProportionallyDown
        starView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(backingView)
        addSubview(dotView)
        addSubview(starView)

        NSLayoutConstraint.activate([
            backingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backingView.topAnchor.constraint(equalTo: topAnchor),
            backingView.bottomAnchor.constraint(equalTo: bottomAnchor),

            dotView.centerXAnchor.constraint(equalTo: centerXAnchor),
            dotView.centerYAnchor.constraint(equalTo: centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 9.5),
            dotView.heightAnchor.constraint(equalToConstant: 9.5),

            starView.centerXAnchor.constraint(equalTo: centerXAnchor),
            starView.centerYAnchor.constraint(equalTo: centerYAnchor),
            starView.widthAnchor.constraint(equalToConstant: 12.5),
            starView.heightAnchor.constraint(equalToConstant: 12.5),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    func configure(stack: ClipboardStack?, overImage: Bool, animated: Bool) {
        guard let stack else {
            currentStackID = nil
            currentColor = nil
            isHidden = true
            toolTip = nil
            return
        }

        let changed = currentStackID != stack.id || isHidden
        currentStackID = stack.id
        isFavorites = stack.isFavorites
        currentColor = stack.isFavorites ? ClipboardStackColor.amber.nsColor : stack.color.nsColor
        isOverImage = overImage
        isHidden = false
        toolTip = stack.name

        dotView.isHidden = isFavorites
        starView.isHidden = !isFavorites
        if isFavorites {
            starView.image = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(
                    .init(pointSize: 11.5, weight: .semibold)
                        .applying(.init(hierarchicalColor: ClipboardStackColor.amber.nsColor)))
        }
        applyColors()

        if animated && changed && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            let layer
        {
            let pop = CASpringAnimation(keyPath: "transform")
            pop.mass = 0.8
            pop.stiffness = 520
            pop.damping = 22
            pop.fromValue = NSValue(caTransform3D: Theme.Motion.scaled(layer, by: 0.25))
            pop.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            pop.duration = pop.settlingDuration
            layer.add(pop, forKey: "stackBadgePop")
        }
    }

    private func applyColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isOverImage {
            backingView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.56).cgColor
            backingView.layer?.borderWidth = 0.5
            backingView.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        } else {
            backingView.layer?.backgroundColor = NSColor.clear.cgColor
            backingView.layer?.borderWidth = 0
        }
        if let color = currentColor {
            dotView.layer?.backgroundColor = color.cgColor
            dotView.layer?.borderWidth = isOverImage ? 1.0 : 0.5
            dotView.layer?.borderColor = (isOverImage
                ? NSColor.white.withAlphaComponent(0.85)
                : (isDark ? NSColor.white.withAlphaComponent(0.18) : NSColor.black.withAlphaComponent(0.10))
            ).cgColor
        }
        CATransaction.commit()
    }
}
