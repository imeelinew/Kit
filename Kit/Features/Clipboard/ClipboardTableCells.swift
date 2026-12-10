import AppKit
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

/// Three-zone clipboard card: colored source/stack header, rich content body, and lightweight metadata footer.
final class ClipboardCardView: NSView {
    private let shadowContainer = NSView()
    private let selectionRingView = SelectionRingView()
    private let cardSurface = CardSurfaceView()

    // Zone 1: Header banner
    private let headerContainer = HeaderBannerView()
    private let headerTitleLabel = NSTextField(labelWithString: "")
    private let headerSubtitleLabel = NSTextField(labelWithString: "")
    private let headerIconShadow = NSView()
    private let headerIconView = NSImageView()

    // Zone 2: Content body variants
    private let bodyContainer = NSView()
    private let textBodyLabel = NSTextField(wrappingLabelWithString: "")
    private let imageBodyView = CardImageBodyView()
    private let linkBodyView = CardLinkBodyView()
    private let fileBodyView = CardFileBodyView()

    // Zone 3: Footer metadata strip
    private let footerContainer = NSView()
    private let footerMetaLabel = NSTextField(labelWithString: "")
    private let indexBadgeView = CardIndexBadgeView()

    private var representedID: ClipboardItem.ID?
    private var isSelectedCard = false
    private var isHoveredCard = false
    private var currentHeaderColor: NSColor = NSColor(srgbRed: 0.36, green: 0.42, blue: 0.50, alpha: 1)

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

        cardSurface.translatesAutoresizingMaskIntoConstraints = false

        headerContainer.translatesAutoresizingMaskIntoConstraints = false

        headerTitleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        headerTitleLabel.textColor = .white
        headerTitleLabel.lineBreakMode = .byTruncatingTail
        headerTitleLabel.maximumNumberOfLines = 1
        headerTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        headerSubtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
        headerSubtitleLabel.textColor = NSColor.white.withAlphaComponent(0.82)
        headerSubtitleLabel.lineBreakMode = .byTruncatingTail
        headerSubtitleLabel.maximumNumberOfLines = 1
        headerSubtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerSubtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        headerIconShadow.wantsLayer = true
        headerIconShadow.translatesAutoresizingMaskIntoConstraints = false
        headerIconShadow.layer?.shadowColor = NSColor.black.cgColor
        headerIconShadow.layer?.shadowOpacity = 0.22
        headerIconShadow.layer?.shadowRadius = 4
        headerIconShadow.layer?.shadowOffset = CGSize(width: 0, height: -1)

        headerIconView.imageScaling = .scaleProportionallyUpOrDown
        headerIconView.translatesAutoresizingMaskIntoConstraints = false
        headerIconShadow.addSubview(headerIconView)

        headerContainer.addSubview(headerTitleLabel)
        headerContainer.addSubview(headerSubtitleLabel)
        headerContainer.addSubview(headerIconShadow)

        bodyContainer.wantsLayer = true
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false

        textBodyLabel.isEditable = false
        textBodyLabel.isSelectable = false
        textBodyLabel.drawsBackground = false
        textBodyLabel.isBezeled = false
        textBodyLabel.lineBreakMode = .byTruncatingTail
        textBodyLabel.maximumNumberOfLines = 8
        textBodyLabel.cell?.truncatesLastVisibleLine = true
        textBodyLabel.translatesAutoresizingMaskIntoConstraints = false
        textBodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textBodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        imageBodyView.translatesAutoresizingMaskIntoConstraints = false
        linkBodyView.translatesAutoresizingMaskIntoConstraints = false
        fileBodyView.translatesAutoresizingMaskIntoConstraints = false

        bodyContainer.addSubview(textBodyLabel)
        bodyContainer.addSubview(imageBodyView)
        bodyContainer.addSubview(linkBodyView)
        bodyContainer.addSubview(fileBodyView)

        footerContainer.translatesAutoresizingMaskIntoConstraints = false

        footerMetaLabel.font = .systemFont(ofSize: 11, weight: .regular)
        footerMetaLabel.textColor = .secondaryLabelColor
        footerMetaLabel.alignment = .center
        footerMetaLabel.lineBreakMode = .byTruncatingTail
        footerMetaLabel.maximumNumberOfLines = 1
        footerMetaLabel.translatesAutoresizingMaskIntoConstraints = false

        indexBadgeView.translatesAutoresizingMaskIntoConstraints = false

        footerContainer.addSubview(footerMetaLabel)
        footerContainer.addSubview(indexBadgeView)

        cardSurface.addSubview(headerContainer)
        cardSurface.addSubview(bodyContainer)
        cardSurface.addSubview(footerContainer)

        shadowContainer.addSubview(cardSurface)
        addSubview(shadowContainer)
        addSubview(selectionRingView)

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

            headerContainer.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor),
            headerContainer.topAnchor.constraint(equalTo: cardSurface.topAnchor),
            headerContainer.heightAnchor.constraint(equalToConstant: Theme.Size.cardHeaderHeight),

            headerIconShadow.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -10),
            headerIconShadow.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            headerIconShadow.widthAnchor.constraint(equalToConstant: iconSize),
            headerIconShadow.heightAnchor.constraint(equalToConstant: iconSize),

            headerIconView.leadingAnchor.constraint(equalTo: headerIconShadow.leadingAnchor),
            headerIconView.trailingAnchor.constraint(equalTo: headerIconShadow.trailingAnchor),
            headerIconView.topAnchor.constraint(equalTo: headerIconShadow.topAnchor),
            headerIconView.bottomAnchor.constraint(equalTo: headerIconShadow.bottomAnchor),

            headerTitleLabel.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 14),
            headerTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: headerIconShadow.leadingAnchor, constant: -8),
            headerTitleLabel.topAnchor.constraint(equalTo: headerContainer.topAnchor, constant: 10),

            headerSubtitleLabel.leadingAnchor.constraint(equalTo: headerTitleLabel.leadingAnchor),
            headerSubtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: headerIconShadow.leadingAnchor, constant: -8),
            headerSubtitleLabel.topAnchor.constraint(equalTo: headerTitleLabel.bottomAnchor, constant: 2),

            footerContainer.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor),
            footerContainer.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor),
            footerContainer.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor),
            footerContainer.heightAnchor.constraint(equalToConstant: Theme.Size.cardFooterHeight),

            footerMetaLabel.leadingAnchor.constraint(equalTo: footerContainer.leadingAnchor, constant: 12),
            footerMetaLabel.trailingAnchor.constraint(equalTo: footerContainer.trailingAnchor, constant: -48),
            footerMetaLabel.centerYAnchor.constraint(equalTo: footerContainer.centerYAnchor),

            indexBadgeView.trailingAnchor.constraint(equalTo: footerContainer.trailingAnchor, constant: -10),
            indexBadgeView.centerYAnchor.constraint(equalTo: footerContainer.centerYAnchor),

            bodyContainer.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor),
            bodyContainer.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor),
            bodyContainer.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            bodyContainer.bottomAnchor.constraint(equalTo: footerContainer.topAnchor),

            textBodyLabel.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 14),
            textBodyLabel.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -14),
            textBodyLabel.topAnchor.constraint(equalTo: bodyContainer.topAnchor, constant: 12),
            textBodyLabel.bottomAnchor.constraint(lessThanOrEqualTo: bodyContainer.bottomAnchor, constant: -4),

            imageBodyView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            imageBodyView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            imageBodyView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            imageBodyView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),

            linkBodyView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            linkBodyView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            linkBodyView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            linkBodyView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),

            fileBodyView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            fileBodyView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            fileBodyView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            fileBodyView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
        ])

        updateShadow()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        representedID = nil
        isSelectedCard = false
        isHoveredCard = false
        selectionRingView.isHidden = true
        imageBodyView.prepareForReuse()
        linkBodyView.prepareForReuse()
        fileBodyView.prepareForReuse()
        headerIconView.image = nil
        updateShadow()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        cardSurface.needsDisplay = true
        selectionRingView.needsDisplay = true
        indexBadgeView.needsDisplay = true
        updateShadow()
    }

    func configure(
        item: ClipboardItem,
        index: Int,
        stackColor: ClipboardStackColor?,
        selected: Bool,
        hovered: Bool,
        query: String,
        imageURL: URL?,
        locale: Locale,
        store: ClipboardStore?
    ) {
        representedID = item.id
        isSelectedCard = selected
        isHoveredCard = hovered
        selectionRingView.isHidden = !selected
        cardSurface.isSelectedCard = selected
        cardSurface.needsDisplay = true
        updateShadow()

        // Header color: Stack accent color in a Stack tab, or source App brand color in Clipboard tab
        let headerColor = stackColor?.nsColor ?? IconCache.accentColor(forBundleIdentifier: item.sourceBundleID)
        currentHeaderColor = headerColor
        headerContainer.bannerColor = headerColor

        // Header title + relative timestamp
        if let custom = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            headerTitleLabel.stringValue = custom
        } else {
            headerTitleLabel.stringValue = AppLocalization.string(item.typeLabel, locale: locale)
        }
        headerSubtitleLabel.stringValue = Self.relativeTimestamp(for: item.lastCopiedAt, locale: locale)

        // Header source app icon (or kind fallback symbol)
        if let bundleID = item.sourceBundleID,
            let appIcon = IconCache.appIcon(forBundleIdentifier: bundleID, size: 48)
        {
            headerIconView.image = appIcon
            headerIconShadow.isHidden = false
        } else {
            let symbol = NSImage(systemSymbolName: item.kind.symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 22, weight: .medium)
                    .applying(.init(hierarchicalColor: .white.withAlphaComponent(0.9))))
            headerIconView.image = symbol
            headerIconShadow.isHidden = symbol == nil
        }

        // Quick-paste index badge (1...9)
        if index < 9 {
            indexBadgeView.configure(number: index + 1)
            indexBadgeView.isHidden = false
        } else {
            indexBadgeView.isHidden = true
        }

        // Content body & footer metadata
        textBodyLabel.isHidden = true
        imageBodyView.isHidden = true
        linkBodyView.isHidden = true
        fileBodyView.isHidden = true

        if item.hasImagePreview {
            imageBodyView.isHidden = false
            imageBodyView.configure(item: item, imageURL: imageURL, store: store) { [weak self] sizeText in
                guard let self, self.representedID == item.id else { return }
                if let sizeText {
                    self.footerMetaLabel.stringValue = sizeText
                }
            }
            footerMetaLabel.stringValue = AppLocalization.string(item.typeLabel, locale: locale)
        } else if item.kind == .link, let raw = item.text?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        {
            linkBodyView.isHidden = false
            linkBodyView.configure(
                rawURL: raw,
                accentColor: headerColor,
                sourceAppIcon: item.sourceBundleID.flatMap { IconCache.appIcon(forBundleIdentifier: $0, size: 48) },
                query: query
            )
            footerMetaLabel.stringValue = Self.compactDomain(from: raw)
        } else if item.kind == .file {
            fileBodyView.isHidden = false
            fileBodyView.configure(urls: item.fileURLs, locale: locale)
            footerMetaLabel.stringValue = Self.fileFooterText(urls: item.fileURLs, locale: locale)
        } else {
            textBodyLabel.isHidden = false
            let source = item.text ?? ""
            textBodyLabel.attributedStringValue = Self.formattedTextPreview(
                source, kind: item.kind, query: query)
            let charCount = source.count
            footerMetaLabel.stringValue = String(
                format: AppLocalization.string("%lld Characters", locale: locale),
                Int64(charCount))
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
        guard isHoveredCard != hovered else { return }
        isHoveredCard = hovered
        updateShadow()
    }

    func refreshThumbnail(item: ClipboardItem, imageURL: URL?, store: ClipboardStore?) {
        guard representedID == item.id, item.hasImagePreview else { return }
        imageBodyView.configure(item: item, imageURL: imageURL, store: store, onDimensions: nil)
    }

    private func updateShadow() {
        guard let layer = shadowContainer.layer else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer.shadowColor = NSColor.black.cgColor
        if isSelectedCard {
            layer.shadowOpacity = isDark ? 0.36 : 0.16
            layer.shadowRadius = 10
            layer.shadowOffset = CGSize(width: 0, height: -3)
        } else if isHoveredCard {
            layer.shadowOpacity = isDark ? 0.28 : 0.13
            layer.shadowRadius = 8
            layer.shadowOffset = CGSize(width: 0, height: -2)
        } else {
            layer.shadowOpacity = isDark ? 0.22 : 0.08
            layer.shadowRadius = 6
            layer.shadowOffset = CGSize(width: 0, height: -2)
        }
    }

    private static func formattedTextPreview(
        _ raw: String, kind: ClipboardItem.Kind, query: String
    ) -> NSAttributedString {
        // Trim leading blank lines and cap preview slice so giant pastes render instantaneously.
        let trimmed = raw.trimmingCharacters(in: .newlines)
        let preview = String(trimmed.prefix(480))
        let isMono = kind == .path
        let font: NSFont = isMono
            ? .monospacedSystemFont(ofSize: 12, weight: .regular)
            : .systemFont(ofSize: 12.5, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.28
        paragraph.lineBreakMode = .byTruncatingTail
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

    private static func compactDomain(from raw: String) -> String {
        if let url = URL(string: raw), let host = url.host, !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return raw.replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .prefix(36)
            .description
    }

    private static func fileFooterText(urls: [URL], locale: Locale) -> String {
        if urls.count > 1 {
            let fmt = AppLocalization.string("%@ Files", locale: locale)
            if fmt != "%@ Files" {
                return String(format: fmt, urls.count.formatted(.number.locale(locale)))
            }
            return locale.identifier.hasPrefix("zh") ? "\(urls.count) 个文件" : "\(urls.count) Files"
        }
        if let ext = urls.first?.pathExtension, !ext.isEmpty {
            return ext.uppercased()
        }
        return AppLocalization.string("File", locale: locale)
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
        let top = base.blended(withFraction: 0.08, of: .white) ?? base
        let bottom = base.blended(withFraction: 0.06, of: .black) ?? base
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = base.cgColor
        gradientLayer.colors = [top.cgColor, bottom.cgColor]
        CATransaction.commit()
    }
}

private final class CardIndexBadgeView: NSView {
    private let label = NSTextField(labelWithString: "")

    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        label.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(number: Int) {
        label.stringValue = "⌘ \(number)"
    }

    override func updateLayer() {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = 5.5
        layer.cornerCurve = .continuous
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = NSColor.labelColor.withAlphaComponent(0.065).cgColor
        }
        CATransaction.commit()
    }
}

// MARK: - Image Body

private final class CardImageBodyView: NSView {
    private let imageLayer = CALayer()
    private let fallbackSymbol = NSImageView()
    private var loadTask: Task<Void, Never>?
    private var currentURL: URL?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        imageLayer.contentsGravity = .resizeAspectFill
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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        currentURL = nil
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
        if currentURL == imageURL, imageLayer.contents != nil {
            return
        }
        loadTask?.cancel()
        currentURL = imageURL
        fallbackSymbol.isHidden = true

        if let cached = ImageThumbnail.cached(imageURL, maxPixel: ImageThumbnail.rowMaxPixel) {
            setImage(cached)
            onDimensions?(nil)
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = nil
        CATransaction.commit()

        let expectedURL = imageURL
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let loaded = await ImageThumbnail.loadAsync(
                expectedURL, maxPixel: ImageThumbnail.rowMaxPixel, priority: .visibleRow)
            guard !Task.isCancelled, self.currentURL == expectedURL else { return }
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = cgImage ?? image
        CATransaction.commit()
    }
}

// MARK: - Link Body (Paste-inspired tinted hero + frosted tile + title/host)

private final class CardLinkBodyView: NSView {
    private let heroView = LinkHeroBackdropView()
    private let tileView = LinkHeroTileView()
    private let tileIconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let urlLabel = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        heroView.translatesAutoresizingMaskIntoConstraints = false
        tileView.translatesAutoresizingMaskIntoConstraints = false

        tileIconView.imageScaling = .scaleProportionallyUpOrDown
        tileIconView.translatesAutoresizingMaskIntoConstraints = false
        tileView.addSubview(tileIconView)
        heroView.addSubview(tileView)

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        urlLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        urlLabel.textColor = .secondaryLabelColor
        urlLabel.lineBreakMode = .byTruncatingTail
        urlLabel.maximumNumberOfLines = 1
        urlLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(heroView)
        addSubview(titleLabel)
        addSubview(urlLabel)

        NSLayoutConstraint.activate([
            heroView.leadingAnchor.constraint(equalTo: leadingAnchor),
            heroView.trailingAnchor.constraint(equalTo: trailingAnchor),
            heroView.topAnchor.constraint(equalTo: topAnchor),
            heroView.heightAnchor.constraint(equalToConstant: 112),

            tileView.centerXAnchor.constraint(equalTo: heroView.centerXAnchor),
            tileView.centerYAnchor.constraint(equalTo: heroView.centerYAnchor),
            tileView.widthAnchor.constraint(equalToConstant: 54),
            tileView.heightAnchor.constraint(equalToConstant: 54),

            tileIconView.centerXAnchor.constraint(equalTo: tileView.centerXAnchor),
            tileIconView.centerYAnchor.constraint(equalTo: tileView.centerYAnchor),
            tileIconView.widthAnchor.constraint(equalToConstant: 34),
            tileIconView.heightAnchor.constraint(equalToConstant: 34),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            titleLabel.topAnchor.constraint(equalTo: heroView.bottomAnchor, constant: 12),

            urlLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            urlLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            urlLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        tileIconView.image = nil
    }

    func configure(rawURL: String, accentColor: NSColor, sourceAppIcon: NSImage?, query: String) {
        heroView.accentColor = accentColor
        if let sourceAppIcon {
            tileIconView.image = sourceAppIcon
        } else {
            tileIconView.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 24, weight: .medium)
                    .applying(.init(hierarchicalColor: .white)))
        }

        let parsed = URL(string: rawURL)
        let host = (parsed?.host ?? "").replacingOccurrences(of: "www.", with: "")
        let cleanDisplay = rawURL
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
        let pathComponent = parsed?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        let headline: String
        if !pathComponent.isEmpty, let last = parsed?.lastPathComponent, !last.isEmpty, last != "/" {
            headline = last.removingPercentEncoding ?? last
        } else if !host.isEmpty {
            headline = host
        } else {
            headline = cleanDisplay
        }

        let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.attributedStringValue = SearchHighlight.nsAttributed(
            headline, query: query, font: titleFont, foreground: .labelColor)
        let urlFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        urlLabel.attributedStringValue = SearchHighlight.nsAttributed(
            cleanDisplay, query: query, font: urlFont, foreground: .secondaryLabelColor)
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
        layer.cornerRadius = 14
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

// MARK: - File Body

private final class CardFileBodyView: NSView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(wrappingLabelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        nameLabel.textColor = .labelColor
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.maximumNumberOfLines = 2
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        pathLabel.font = .systemFont(ofSize: 10.5, weight: .regular)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.alignment = .center
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.maximumNumberOfLines = 1
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(pathLabel)

        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            iconView.widthAnchor.constraint(equalToConstant: 56),
            iconView.heightAnchor.constraint(equalToConstant: 56),

            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            nameLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 10),

            pathLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            pathLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            pathLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        iconView.image = nil
    }

    func configure(urls: [URL], locale: Locale) {
        guard let first = urls.first else { return }
        if FileManager.default.fileExists(atPath: first.path) {
            iconView.image = IconCache.icon(forFile: first.path, size: 64)
            pathLabel.stringValue = first.deletingLastPathComponent().path
                .replacingOccurrences(of: NSHomeDirectory(), with: "~")
        } else {
            iconView.image = NSImage(systemSymbolName: "doc.questionmark", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 36, weight: .regular))
            iconView.contentTintColor = .secondaryLabelColor
            pathLabel.stringValue = AppLocalization.string("File Not Found", locale: locale)
        }
        if urls.count == 1 {
            nameLabel.stringValue = first.lastPathComponent
        } else {
            nameLabel.stringValue = urls.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
        }
    }
}
