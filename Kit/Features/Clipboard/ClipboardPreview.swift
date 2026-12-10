import AppKit
import QuartzCore
import SwiftUI

/// Pure content-only Quick Look view for non-image clipboard entries (no metadata/info table).
struct ClipboardQuickLookContent: View {
    let item: ClipboardItem
    let query: String
    @Bindable var vm: PaletteViewModel
    let store: ClipboardStore
    let settings: AppSettings

    var body: some View {
        let payload = (vm.preparedPreview?.matches(item) == true ? vm.preparedPreview : nil)
            ?? ClipboardPreviewPayload.cached(for: item)
        Group {
            switch item.kind {
            case .text, .path, .link, .markdown:
                let source = item.text ?? ""
                if let terminalText = payload?.terminalText {
                    TerminalTextPreview(layout: terminalText, query: query).equatable()
                } else if item.kind == .markdown, settings.renderMarkdown {
                    MarkdownPreview(source: source, query: query).equatable()
                } else {
                    ClipboardTextPreview(text: source, query: query).equatable()
                }
            case .file:
                if let state = payload?.details.contentState, state == .ready {
                    if item.fileURLs.count == 1 {
                        ClipboardFilePreview(url: item.fileURLs[0])
                    } else {
                        ClipboardFileCollectionPreview(
                            urls: item.fileURLs, availability: payload?.details.fileAvailability ?? [])
                    }
                } else {
                    ClipboardUnavailablePreview(
                        symbol: "doc", state: payload?.details.contentState ?? .loading)
                }
            case .image:
                EmptyView()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: item.id) {
            let loaded = await ClipboardPreviewPayload.load(
                for: item, imageURL: store.imageURL(for: item), store: store)
            guard !Task.isCancelled else { return }
            vm.acceptPreview(loaded)
        }
    }
}

struct ClipboardPreview: View {
    private struct LoadID: Hashable {
        let itemID: ClipboardItem.ID
        let copiedAt: Date
    }

    private struct HighlightLoadID: Hashable {
        let url: URL
        let version: UInt64
    }

    let item: ClipboardItem?
    var query: String = ""
    @Bindable var vm: PaletteViewModel
    let store: ClipboardStore
    let settings: AppSettings

    @State private var imageHighlights: ImageSearchHighlightPayload?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var loadID: LoadID? {
        item.map {
            LoadID(itemID: $0.id, copiedAt: $0.lastCopiedAt)
        }
    }

    var body: some View {
        let payload = item.flatMap { item in
            (vm.preparedPreview?.matches(item) == true ? vm.preparedPreview : nil)
                ?? ClipboardPreviewPayload.cached(for: item)
        }
        let _ = store.revision
        let information = item.map {
            ClipboardInfoSection(
                rows: ClipboardInfoSection.makeRows(
                    item: $0, details: payload?.details ?? .init(), store: store, settings: settings))
        }
        ClipboardPreviewContainer(
            itemID: item?.id, kind: item.map { $0.hasImagePreview ? .image : $0.kind }, informationHeight: information?.contentHeight ?? 0,
            reduceMotion: reduceMotion,
            content: Group { if let item { content(for: item, payload: payload) } },
            information: Group { if let information { information } })
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: vm.isPreviewActive ? loadID : nil) {
            guard vm.isPreviewActive, let item else { return }
            while !Task.isCancelled {
                let payload = await ClipboardPreviewPayload.load(
                    for: item, imageURL: store.imageURL(for: item), store: store)
                guard !Task.isCancelled else { return }
                vm.acceptPreview(payload)
                guard item.isFileBacked else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    let changed = await Task.detached(priority: .utility) {
                        var changed = false
                        for url in item.fileURLs {
                            changed = ImageThumbnail.refreshFile(at: url) || changed
                        }
                        return changed
                    }.value
                    guard !Task.isCancelled else { return }
                    if changed || !payload.matches(item) {
                        if changed {
                            NotificationCenter.default.post(
                                name: ImageThumbnail.fileDidChange, object: nil)
                        }
                        break
                    }
                }
            }
        }
        .task(id: imageHighlightURL.map {
            HighlightLoadID(url: $0, version: ImageThumbnail.fileVersion(for: $0))
        }) {
            guard let url = imageHighlightURL else {
                imageHighlights = nil
                return
            }
            let payload = await ImageSearchHighlightPayload.load(url)
            guard !Task.isCancelled else { return }
            imageHighlights = payload
        }
    }

    private var imageHighlightURL: URL? {
        guard let item, item.hasImagePreview,
            !ClipboardImageTextRecognition.normalizedText(query).isEmpty
        else { return nil }
        return store.imageURL(for: item)
    }

    @ViewBuilder
    private func content(for item: ClipboardItem, payload: ClipboardPreviewPayload?) -> some View {
        if item.hasImagePreview {
            let imageURL = store.imageURL(for: item)
            let highlights = imageURL.flatMap { url in
                ImageSearchHighlightPayload.cached(for: url)
                    ?? (imageHighlights?.matches(url) == true ? imageHighlights : nil)
            }?.layout.matchingBounds(query: query) ?? []
            Group {
                if let image = payload?.image {
                    ClipboardPreviewImage(
                        image: image, highlights: highlights, isPresented: vm.imageQuickLookOpen
                    ) {
                        vm.toggleImageQuickLook(for: item.id)
                    }
                } else {
                    ClipboardUnavailablePreview(
                        symbol: "photo", state: payload?.details.contentState ?? .loading)
                }
            }
            // Anchor to the preview image's fitted bounds, not the full preview pane, so the
            // NSPopover arrow points at the image and placement can avoid covering it.
            .overlay {
                ImageQuickLookAnchor(
                    url: payload?.image == nil ? nil : imageURL,
                    highlights: highlights,
                    sourceVersion: imageURL.map { ImageThumbnail.fileVersion(for: $0) } ?? 0,
                    pixelSize: payload?.details.pixelSize,
                    isPresented: Binding(
                        get: { vm.imageQuickLookOpen },
                        set: { vm.imageQuickLookOpen = $0 }
                    ),
                    onActions: { vm.openActions(for: item.id) }
                )
            }
        } else {
            switch item.kind {
            case .text, .path, .link, .markdown:
                textContent(for: item, payload: payload)
            case .file:
                if let state = payload?.details.contentState, state == .ready {
                    if item.fileURLs.count == 1 {
                        ClipboardFilePreview(url: item.fileURLs[0])
                    } else {
                        ClipboardFileCollectionPreview(
                            urls: item.fileURLs, availability: payload?.details.fileAvailability ?? [])
                    }
                } else {
                    ClipboardUnavailablePreview(
                        symbol: "doc", state: payload?.details.contentState ?? .loading)
                }
            case .image:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func textContent(for item: ClipboardItem, payload: ClipboardPreviewPayload?) -> some View {
        let source = item.text ?? ""
        if let terminalText = payload?.terminalText {
            TerminalTextPreview(layout: terminalText, query: query).equatable()
        } else if payload != nil || !ClipboardTextClassifier.preservesTerminalLayout(for: item, text: source) {
            if item.kind == .markdown, settings.renderMarkdown {
                MarkdownPreview(source: source, query: query).equatable()
            } else {
                ClipboardTextPreview(text: source, query: query).equatable()
            }
        }
    }
}

/// The whole status group fills the allocated preview region, not the information pane
private struct ClipboardUnavailablePreview: View {
    let symbol: String
    let state: ClipboardPreviewPayload.ContentState

    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tertiary)
            if state == .notFound {
                Text("File Not Found")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .fixedSize()
            } else if state == .unavailablePreview {
                Text("Unable to Preview")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .id(state)
        .accessibilityElement(children: .combine)
    }
}

private struct ClipboardFilePreview: View {
    let url: URL

    var body: some View {
        VStack(spacing: Theme.Spacing.lg) {
            ClipboardFileIcon(url: url, size: 72)
            Text(url.lastPathComponent)
                .font(.system(size: 13, weight: .medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.xl)
        .accessibilityElement(children: .combine)
    }
}

private struct ClipboardFileCollectionPreview: View {
    let urls: [URL]
    let availability: [ClipboardFileAccess.Availability]
    @Environment(\.locale) private var locale

    private var availableCount: Int? {
        guard availability.count == urls.count, !availability.contains(.needsPermission) else { return nil }
        return availability.filter { $0 == .available }.count
    }

    private var height: CGFloat {
        min(320, CGFloat(urls.count) * 50)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            if let count = availableCount, count < urls.count {
                Text(String(
                    format: AppLocalization.string("%@ Files, %@ Available", locale: locale),
                    urls.count.formatted(.number.locale(locale)), count.formatted(.number.locale(locale))))
                    .font(.system(size: 13, weight: .medium))
            }
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                        HStack(spacing: Theme.Spacing.md) {
                            ClipboardFileIcon(url: url, size: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(url.lastPathComponent)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(availability.indices.contains(index) && availability[index] == .missing
                                    ? AppLocalization.string("File Not Found", locale: locale) : url.path)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Theme.Spacing.sm)
                        .frame(height: 50)
                        .accessibilityElement(children: .combine)
                    }
                }
                .background(DisableScrollBounce().allowsHitTesting(false))
            }
            .frame(minHeight: 0, idealHeight: height, maxHeight: height)
            .background(Color.primary.opacity(0.025))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
    }
}

private struct ClipboardFileIcon: View {
    let url: URL
    let size: CGFloat

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: url.hasDirectoryPath ? "folder" : "doc")
                    .resizable()
                    .symbolRenderingMode(.hierarchical)
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(.secondary)
                    .padding(size / 7)
            }
        }
        .frame(width: size, height: size)
        .task(id: "\(url.absoluteString)#\(ImageThumbnail.fileVersion(for: url))") {
            let version = ImageThumbnail.fileVersion(for: url)
            image = nil
            let loaded = await IconCache.loadAsync(forFile: url.path, version: version, size: max(size, 48))
            guard !Task.isCancelled, version == ImageThumbnail.fileVersion(for: url) else { return }
            image = loaded
        }
    }
}

private struct ClipboardPreviewImage: View {
    let image: NSImage
    let highlights: [CGRect]
    let isPresented: Bool
    let onActivate: () -> Void

    @State private var hovered = false
    @State private var hoverLiftSuppressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var lifted: Bool { isPresented || (hovered && !hoverLiftSuppressed) }

    var body: some View {
        Button(action: onActivate) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .overlay {
                    ImageSearchHighlightOverlay(imageSize: image.size, regions: highlights)
                }
                .clipShape(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(Theme.Colors.cardStroke, lineWidth: 1)
                )
                .shadow(color: .black.opacity(lifted ? 0.14 : 0), radius: 6, x: 0, y: 3)
                .offset(y: lifted && !reduceMotion ? -2 : 0)
                .animation(reduceMotion ? nil : Theme.Motion.menu, value: lifted)
        }
        .buttonStyle(.plain)
        .onHover {
            hovered = $0
            if !$0 { hoverLiftSuppressed = false }
        }
        .onChange(of: isPresented) {
            if !isPresented { hoverLiftSuppressed = true }
        }
        .accessibilityLabel(Text("Content Preview"))
    }
}

/// AppKit owns pane geometry and transitions while the existing renderers stay hosted
private struct ClipboardPreviewContainer<Content: View, Information: View>: NSViewRepresentable {
    let itemID: ClipboardItem.ID?
    let kind: ClipboardItem.Kind?
    let informationHeight: CGFloat
    let reduceMotion: Bool
    let content: Content
    let information: Information

    func makeNSView(context: Context) -> ClipboardPreviewContainerView { ClipboardPreviewContainerView() }

    func updateNSView(_ view: ClipboardPreviewContainerView, context: Context) {
        let environment = context.environment
        view.update(
            itemID: itemID, kind: kind, informationHeight: informationHeight,
            reduceMotion: reduceMotion, locale: environment.locale,
            content: AnyView(content.environment(\.locale, environment.locale)),
            information: AnyView(information.environment(\.locale, environment.locale)))
    }

    static func dismantleNSView(_ view: ClipboardPreviewContainerView, coordinator: ()) {
        view.clear()
    }
}

private final class ClipboardPreviewContainerView: NSView {
    private var current: ClipboardPreviewPane?
    private var pendingEntrance = false
    private var reduceMotion = false
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var canAnimate: Bool {
        !reduceMotion && window?.isVisible == true && (window?.alphaValue ?? 0) > 0
    }

    func update(
        itemID: ClipboardItem.ID?, kind: ClipboardItem.Kind?, informationHeight: CGFloat,
        reduceMotion: Bool, locale: Locale, content: AnyView, information: AnyView
    ) {
        self.reduceMotion = reduceMotion
        let hadCurrent = current != nil
        let changed = current?.itemID != itemID
        if let itemID, let kind {
            if let pane = current {
                if changed { pane.switchItem(to: itemID) }
                pane.update(kind: kind, informationHeight: informationHeight,
                            reduceMotion: reduceMotion, locale: locale,
                            content: content, information: information)
            } else {
                let pane = ClipboardPreviewPane(itemID: itemID, kind: kind)
                pane.frame = bounds
                addSubview(pane)
                current = pane
                pane.update(kind: kind, informationHeight: informationHeight,
                            reduceMotion: reduceMotion, locale: locale,
                            content: content, information: information)
            }
        } else if let old = current {
            old.retireSelection()
            old.clear()
            old.removeFromSuperview()
            current = nil
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        guard changed else { return }
        let incoming = current
        incoming?.alphaValue = 1
        guard canAnimate else {
            pendingEntrance = !reduceMotion && incoming != nil && bounds.isEmpty
            return
        }
        if bounds.isEmpty {
            pendingEntrance = incoming != nil
            return
        }
        pendingEntrance = false
        if let layer = incoming?.layer {
            // Removing the previous pane immediately avoids overlapping two pages of text.
            Theme.Motion.rise(layer, lift: 7, scale: 0.985, fromOpacity: hadCurrent ? 0.25 : 0)
        }
    }

    override func layout() {
        super.layout()
        current?.frame = bounds
        if pendingEntrance, !bounds.isEmpty {
            pendingEntrance = false
            if canAnimate, let layer = current?.layer {
                current?.layoutSubtreeIfNeeded()
                Theme.Motion.rise(layer, lift: 8, scale: 0.975)
            }
        }
    }

    func clear() {
        current?.clear()
        current?.removeFromSuperview()
        current = nil
    }
}

private final class ClipboardPreviewPane: NSView, PreviewSelectionOwner {
    private(set) var itemID: ClipboardItem.ID
    private var kind: ClipboardItem.Kind
    private var content = NSHostingController(rootView: AnyView(EmptyView()))
    private let information = PreviewInformationScrollView()
    private let title = NSTextField(labelWithString: "")
    private var informationHeight: CGFloat = 0
    private var isRetiring = false
    override var isFlipped: Bool { true }

    var isPreviewSelectionCurrent: Bool {
        guard !isRetiring else { return false }
        guard let panel = window as? PalettePanel else { return true }
        return panel.paletteViewModel?.selectedID == itemID
    }

    func switchItem(to nextID: ClipboardItem.ID) {
        itemID = nextID
        isRetiring = false
        func resetTextView(in view: NSView) {
            if let text = view as? PreviewTextView {
                text.setSelectedRange(NSRange(location: 0, length: 0))
            }
            view.subviews.forEach { resetTextView(in: $0) }
        }
        resetTextView(in: content.view)
        information.contentView.scroll(to: .zero)
        information.reflectScrolledClipView(information.contentView)
    }

    func retireSelection() {
        isRetiring = true
        func clearSelection(in view: NSView) {
            if let text = view as? PreviewTextView {
                text.setSelectedRange(NSRange(location: 0, length: 0))
                text.isSelectable = false
            }
            view.subviews.forEach { clearSelection(in: $0) }
        }
        clearSelection(in: content.view)
    }

    init(itemID: ClipboardItem.ID, kind: ClipboardItem.Kind) {
        self.itemID = itemID
        self.kind = kind
        super.init(frame: .zero)
        wantsLayer = true
        prepare(content, for: kind)
        addSubview(content.view)
        title.font = .systemFont(ofSize: 11)
        title.textColor = .secondaryLabelColor
        addSubview(title)
        addSubview(information)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func prepare(_ hosting: NSHostingController<AnyView>, for kind: ClipboardItem.Kind) {
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        // A hosted renderer must not draw over the header or information region, while
        // image previews need unclipped bounds for their hover lift and drop shadow.
        hosting.view.wantsLayer = true
        hosting.view.layer?.masksToBounds = kind != .image
    }

    func update(kind: ClipboardItem.Kind, informationHeight: CGFloat, reduceMotion: Bool,
                locale: Locale, content root: AnyView, information: AnyView) {
        let changedKind = self.kind != kind
        self.kind = kind
        self.informationHeight = informationHeight
        title.stringValue = AppLocalization.string("Information", locale: locale)
        self.information.update(content: information, height: max(0, informationHeight - 40))
        if changedKind {
            let old = content
            let replacement = NSHostingController(rootView: root)
            prepare(replacement, for: kind)
            replacement.view.frame = old.view.frame
            addSubview(replacement.view, positioned: .above, relativeTo: old.view)
            content = replacement
            old.rootView = AnyView(EmptyView())
            old.view.removeFromSuperview()
            needsLayout = true
            layoutSubtreeIfNeeded()
            if !reduceMotion, window?.isVisible == true, (window?.alphaValue ?? 0) > 0,
                let layer = replacement.view.layer
            {
                Theme.Motion.rise(layer, lift: 7, scale: 0.98, fromOpacity: 0.2)
            }
        } else {
            content.rootView = root
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 40)
        let padding: CGFloat = kind == .image ? 0 : 12
        let initialAvailable = max(0, bounds.height * 0.6 - padding * 2)
        let firstFit = content.sizeThatFits(in: CGSize(width: width, height: initialAvailable))
        let measured = firstFit.height + padding * 2
        let infoHeight = min(informationHeight, max(bounds.height * 0.4, bounds.height - measured))
        let previewHeight = max(0, bounds.height - infoHeight)
        let available = max(0, previewHeight - padding * 2)
        let fittedHeight = abs(available - initialAvailable) < 0.5
            ? firstFit.height
            : content.sizeThatFits(in: CGSize(width: width, height: available)).height
        content.view.frame = NSRect(x: 20, y: padding, width: width, height: min(available, fittedHeight))
        let titleHeight = title.intrinsicContentSize.height
        title.frame = NSRect(x: 26, y: previewHeight + 12 + (28 - titleHeight) / 2,
                             width: max(0, width - 16), height: titleHeight)
        information.frame = NSRect(x: 20, y: previewHeight + 40,
                                    width: width, height: max(0, infoHeight - 40))
    }

    func clear() {
        content.rootView = AnyView(EmptyView())
        information.update(content: AnyView(EmptyView()), height: 0)
    }
}

private final class PreviewInformationScrollView: KitScrollView {
    private let hosting = NSHostingController(rootView: AnyView(EmptyView()))
    private let document = PreviewInformationDocument()
    private var rowsHeight: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        contentInsets = NSEdgeInsets()
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        document.addSubview(hosting.view)
        installDocumentView(document)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(content: AnyView, height: CGFloat) {
        hosting.rootView = content
        rowsHeight = height
        needsLayout = true
    }

    override func layout() {
        super.layout()
        document.frame = NSRect(x: 0, y: 0, width: contentSize.width, height: rowsHeight)
        hosting.view.frame = NSRect(x: 0, y: 0, width: max(0, contentSize.width - 16), height: rowsHeight)
        updateScrollAppearance()
    }
}

private final class PreviewInformationDocument: NSView {
    override var isFlipped: Bool { true }
}

/// Selection, footer and metadata changes must not reformat unchanged preview text.
struct ClipboardTextPreview: View, Equatable {
    let text: String
    let query: String

    var body: some View {
        let size = NSFont.preferredFont(forTextStyle: .subheadline).pointSize
        AttributedTextPreview(
            nsAttributed: SearchHighlight.nsAttributed(
                text, query: query, font: ClipboardPreviewFont.regular(ofSize: size)),
            contentID: PreviewContentID(source: text, query: query))
    }
}

/// Information rows keep their geometry while the complete preview payload loads off-main.
private struct ClipboardInfoSection: View {
    let rows: [InfoRow]

    struct InfoRow: Identifiable {
        let label: String
        let value: String
        var localizesValue = false
        var icon: NSImage?
        var id: String { label }
    }

    @MainActor private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    var contentHeight: CGFloat {
        12 + 28 + CGFloat(rows.count) * 28
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: Theme.Spacing.sm) {
                    Text(LocalizedStringKey(row.label)).foregroundStyle(.secondary)
                    Spacer(minLength: Theme.Spacing.lg)
                    if let icon = row.icon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 16, height: 16)
                    }
                    Group {
                        if row.localizesValue {
                            Text(LocalizedStringKey(row.value))
                        } else {
                            Text(row.value)
                        }
                    }
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
                .font(.system(size: 11))
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background {
                    if index.isMultiple(of: 2) {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.primary.opacity(0.025))
                    }
                }
            }
        }
    }

    @MainActor
    static func makeRows(
        item: ClipboardItem, details: ClipboardPreviewPayload.Details,
        store: ClipboardStore, settings: AppSettings
    ) -> [InfoRow] {
        let locale = settings.language.locale
        var rows: [InfoRow] = []
        if let bundleID = item.sourceBundleID,
            let url = IconCache.applicationURL(forBundleIdentifier: bundleID)
        {
            rows.append(InfoRow(
                label: "Source", value: url.deletingPathExtension().lastPathComponent,
                icon: IconCache.icon(forFile: url.path)))
        }
        rows.append(InfoRow(label: "Type", value: item.typeLabel, localizesValue: true))
        if let stackID = store.stackID(for: item.id),
            let stack = store.stacks.first(where: { $0.id == stackID })
        {
            rows.append(InfoRow(label: "Stack", value: stack.displayName(locale: locale)))
        }
        let filePathRow = InfoRow(label: "Path", value: item.fileURLs.map(\.path).joined(separator: ", "))
        let sizeRow = InfoRow(label: "Size", value: details.fileBytes.map {
            Int64($0).formatted(.byteCount(style: .file).locale(locale))
        } ?? "—")
        switch item.kind {
        case .text, .markdown, .link, .path:
            rows.append(InfoRow(label: "Characters", value: details.characters.map {
                $0.formatted(.number.locale(locale))
            } ?? "—"))
            rows.append(InfoRow(label: "Words", value: details.words.map {
                $0.formatted(.number.locale(locale))
            } ?? "—"))
        case .image:
            if item.isFileBacked { rows.append(filePathRow) }
            if details.contentState == .loading || details.pixelSize != nil {
                rows.append(InfoRow(label: "Dimensions", value: details.pixelSize.map {
                    "\(Int($0.width))×\(Int($0.height))"
                } ?? "—"))
            }
            if details.contentState == .loading || details.fileBytes != nil { rows.append(sizeRow) }
        case .file:
            if item.fileIsImage, details.contentState == .loading || details.pixelSize != nil {
                rows.append(InfoRow(label: "Dimensions", value: details.pixelSize.map {
                    "\(Int($0.width))×\(Int($0.height))"
                } ?? "—"))
            }
            if item.fileURLs.count > 1 {
                rows.append(InfoRow(label: "Count", value: item.fileURLs.count.formatted(.number.locale(locale))))
            }
            rows.append(filePathRow)
            if details.contentState == .loading || details.fileBytes != nil { rows.append(sizeRow) }
        }
        Self.timestampFormatter.locale = locale
        if item.copyCount > 1 {
            rows.append(InfoRow(label: "Times copied", value: item.copyCount.formatted(.number.locale(locale))))
            rows.append(InfoRow(label: "Last copied", value: Self.timestampFormatter.string(from: item.lastCopiedAt)))
            rows.append(InfoRow(label: "First copied", value: Self.timestampFormatter.string(from: item.firstCopiedAt)))
        } else {
            rows.append(InfoRow(label: "Copied", value: Self.timestampFormatter.string(from: item.lastCopiedAt)))
        }
        return rows
    }
}
