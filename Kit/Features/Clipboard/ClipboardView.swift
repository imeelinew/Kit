import AppKit
import QuartzCore
import SwiftUI

/// Horizontal Paste-style clipboard card shelf backed by native `NSCollectionView` for instant
/// cold opens, cell reuse, horizontal thumbnail prefetching, and smooth wheel/trackpad scrolling.
struct ClipboardCardShelf: NSViewRepresentable {
    let results: [ClipboardItem]
    let resultsGeneration: UInt64
    var resultsKindFilter: ClipboardKindFilter = .all
    var resultsStackFilter: ClipboardStack.ID? = nil
    var activeStackColor: ClipboardStackColor? = nil
    var resultsStackAdvances: Bool = true
    let hasMoreResults: Bool
    let selectedID: ClipboardItem.ID?
    let commandHeld: Bool
    let holdToPaste: Bool
    let query: String
    let scroll: ScrollIntent
    let interactionEnabled: Bool
    let store: ClipboardStore
    let onSelect: (ClipboardItem) -> Void
    let onActivate: (ClipboardItem, Bool) -> Void
    let onActions: (ClipboardItem, CGPoint) -> Void
    let onSelectedFrameChange: (CGRect) -> Void
    let onLoadMore: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ClipboardShelfScrollView {
        context.coordinator.makeScrollView()
    }

    static func dismantleNSView(_ nsView: ClipboardShelfScrollView, coordinator: Coordinator) {
        coordinator.stop()
    }

    func updateNSView(_ scrollView: ClipboardShelfScrollView, context: Context) {
        context.coordinator.update(
            results: results,
            resultsGeneration: resultsGeneration,
            resultsKindFilter: resultsKindFilter,
            resultsStackFilter: resultsStackFilter,
            activeStackColor: activeStackColor,
            resultsStackAdvances: resultsStackAdvances,
            hasMoreResults: hasMoreResults,
            selectedID: selectedID,
            commandHeld: commandHeld,
            holdToPaste: holdToPaste,
            query: query,
            scroll: scroll,
            interactionEnabled: interactionEnabled,
            locale: context.environment.locale,
            store: store,
            onSelect: onSelect,
            onActivate: onActivate,
            onActions: onActions,
            onSelectedFrameChange: onSelectedFrameChange,
            onLoadMore: onLoadMore
        )
    }

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
        private var items: [ClipboardItem] = []
        private var itemIndexByID: [ClipboardItem.ID: Int] = [:]
        private var selectedID: ClipboardItem.ID?
        private var commandHeld = false
        private var query = ""
        private var locale = Locale.current
        private var activeStackColor: ClipboardStackColor?
        private weak var store: ClipboardStore?
        private var onSelect: ((ClipboardItem) -> Void)?
        private var onActivate: ((ClipboardItem, Bool) -> Void)?
        private var onActions: ((ClipboardItem, CGPoint) -> Void)?
        private var onSelectedFrameChange: ((CGRect) -> Void)?
        private var onLoadMore: (() -> Void)?

        private weak var hostedScrollView: ClipboardShelfScrollView?
        private var boundsToken: NotificationToken?
        private var fileDidChangeToken: NotificationToken?
        private var lastResultsGeneration: UInt64?
        private var lastKindFilter: ClipboardKindFilter?
        private var lastStackFilter: ClipboardStack.ID?
        private var lastStackColor: ClipboardStackColor?
        private var lastScroll: ScrollIntent?
        private var lastReportedFrame: CGRect = .zero
        private var lastBoundsOriginX: CGFloat = 0
        private var scrollingRight = true
        private let thumbnailPrefetcher = ImageThumbnail.RowPrefetcher()
        private var thumbnailPrefetchQueued = false
        private var thumbnailPrefetchStopped = false

        private var collectionView: ClipboardShelfCollectionView? {
            hostedScrollView?.documentView as? ClipboardShelfCollectionView
        }

        func makeScrollView() -> ClipboardShelfScrollView {
            let layout = NSCollectionViewFlowLayout()
            layout.scrollDirection = .horizontal
            let pad = Theme.Size.cardOuterPadding
            layout.itemSize = NSSize(
                width: Theme.Size.cardWidth + pad * 2,
                height: Theme.Size.cardHeight + pad * 2)
            layout.minimumLineSpacing = Theme.Size.cardSpacing
            layout.minimumInteritemSpacing = 0
            layout.sectionInset = NSEdgeInsets(top: 7, left: 15, bottom: 15, right: 15)

            let collectionView = ClipboardShelfCollectionView()
            collectionView.collectionViewLayout = layout
            collectionView.backgroundColors = [.clear]
            collectionView.isSelectable = false
            collectionView.allowsMultipleSelection = false
            collectionView.register(
                ClipboardCardItem.self,
                forItemWithIdentifier: ClipboardCardItem.reuseIdentifier)
            collectionView.dataSource = self
            collectionView.delegate = self

            collectionView.onClickIndex = { [weak self] index, clickCount, shiftHeld in
                self?.handleClick(at: index, clickCount: clickCount, shiftHeld: shiftHeld)
            }
            collectionView.onSelectIndex = { [weak self] index in
                self?.handleSelectOnly(at: index)
            }
            collectionView.onHoldActivateIndex = { [weak self] index, shiftHeld in
                self?.handleHoldActivate(at: index, shiftHeld: shiftHeld)
            }
            collectionView.onRightClickIndex = { [weak self] index, windowPoint in
                self?.handleRightClick(at: index, windowPoint: windowPoint)
            }

            let scrollView = ClipboardShelfScrollView()
            scrollView.drawsBackground = false
            scrollView.verticalScrollElasticity = .none
            scrollView.horizontalScrollElasticity = .allowed
            // Attach documentView BEFORE disabling scrollers: NSCollectionViewFlowLayout(.horizontal)
            // re-enables hasHorizontalScroller when attached to an NSScrollView.
            scrollView.documentView = collectionView
            scrollView.scrollerStyle = .overlay
            scrollView.autohidesScrollers = true
            scrollView.hasVerticalScroller = false
            scrollView.hasHorizontalScroller = false
            scrollView.verticalScroller = nil
            scrollView.horizontalScroller = nil
            scrollView.contentView.postsBoundsChangedNotifications = true

            let boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.boundsChanged() }
            }
            boundsToken = NotificationToken(boundsObserver, center: .default)

            let fileObserver = NotificationCenter.default.addObserver(
                forName: ImageThumbnail.fileDidChange, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshVisibleThumbnails() }
            }
            fileDidChangeToken = NotificationToken(fileObserver, center: .default)

            hostedScrollView = scrollView
            return scrollView
        }

        func update(
            results: [ClipboardItem], resultsGeneration: UInt64,
            resultsKindFilter: ClipboardKindFilter, resultsStackFilter: ClipboardStack.ID?,
            activeStackColor: ClipboardStackColor?,
            resultsStackAdvances: Bool, hasMoreResults: Bool,
            selectedID: ClipboardItem.ID?, commandHeld: Bool, holdToPaste: Bool, query: String,
            scroll: ScrollIntent, interactionEnabled: Bool, locale: Locale, store: ClipboardStore,
            onSelect: @escaping (ClipboardItem) -> Void,
            onActivate: @escaping (ClipboardItem, Bool) -> Void,
            onActions: @escaping (ClipboardItem, CGPoint) -> Void,
            onSelectedFrameChange: @escaping (CGRect) -> Void,
            onLoadMore: @escaping () -> Void
        ) {
            guard let collectionView else { return }
            self.store = store
            self.onSelect = onSelect
            self.onActivate = onActivate
            self.onActions = onActions
            self.onSelectedFrameChange = onSelectedFrameChange
            self.onLoadMore = onLoadMore
            collectionView.interactionEnabled = interactionEnabled
            collectionView.holdToPaste = holdToPaste
            if !interactionEnabled || !holdToPaste {
                collectionView.cancelActiveHold()
            }

            let resultsChanged = lastResultsGeneration != resultsGeneration
            let stackColorChanged = lastStackColor != activeStackColor
            let queryChanged = self.query != query
            let appearanceChanged = queryChanged || self.locale != locale || stackColorChanged
            let filterChanged = lastKindFilter != nil
                && (lastKindFilter != resultsKindFilter || lastStackFilter != resultsStackFilter)
            let selectionChanged = self.selectedID != selectedID
            let commandChanged = self.commandHeld != commandHeld

            self.query = query
            self.locale = locale
            self.activeStackColor = activeStackColor
            self.selectedID = selectedID
            self.commandHeld = commandHeld

            if resultsChanged {
                let previousItems = items
                items = results
                itemIndexByID.removeAll(keepingCapacity: true)
                for (index, item) in results.enumerated() {
                    itemIndexByID[item.id] = index
                }
                lastResultsGeneration = resultsGeneration
                lastKindFilter = resultsKindFilter
                lastStackFilter = resultsStackFilter
                lastStackColor = activeStackColor
                collectionView.clearHover()

                let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                let canAnimateIncremental = !filterChanged && !queryChanged
                    && !previousItems.isEmpty && !results.isEmpty
                    && collectionView.window?.isVisible == true && !reduceMotion
                if canAnimateIncremental && applyIncrementalUpdate(
                    from: previousItems, to: results, in: collectionView)
                {
                    // Animated batch insert/remove pushed existing cards cleanly sideways.
                } else {
                    collectionView.reloadData()
                    if filterChanged && !reduceMotion {
                        cascadeVisibleCards(in: collectionView, advancing: resultsStackAdvances)
                    }
                }
                queueThumbnailPrefetch()
            } else if appearanceChanged {
                lastStackColor = activeStackColor
                reconfigureVisibleCards(in: collectionView)
            } else {
                if selectionChanged {
                    updateVisibleSelection(in: collectionView)
                }
                if commandChanged {
                    updateVisibleCommandBadges(in: collectionView, animated: true)
                }
            }

            if lastScroll != scroll {
                lastScroll = scroll
                applyScroll(scroll, selectedID: selectedID, in: collectionView)
            }

            reportSelectedCardFrame(in: collectionView)
        }

        /// Animates small insertions/removals so newly copied items physically push existing cards
        /// to the right ("挤出去") instead of snapping in place.
        private func applyIncrementalUpdate(
            from previous: [ClipboardItem], to current: [ClipboardItem],
            in collectionView: ClipboardShelfCollectionView
        ) -> Bool {
            let diff = current.map(\.id).difference(from: previous.map(\.id))
            guard !diff.isEmpty, diff.count <= 16 else { return false }

            var removals = Set<IndexPath>()
            var insertions = Set<IndexPath>()
            for change in diff {
                switch change {
                case .remove(let offset, _, _):
                    removals.insert(IndexPath(item: offset, section: 0))
                case .insert(let offset, _, _):
                    insertions.insert(IndexPath(item: offset, section: 0))
                }
            }

            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.28
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                collectionView.animator().performBatchUpdates({
                    if !removals.isEmpty { collectionView.deleteItems(at: removals) }
                    if !insertions.isEmpty { collectionView.insertItems(at: insertions) }
                }, completionHandler: nil)
            }, completionHandler: { [weak self, weak collectionView] in
                MainActor.assumeIsolated {
                    guard let self, let collectionView else { return }
                    self.updateVisibleSelection(in: collectionView)
                    self.updateVisibleCommandBadges(in: collectionView, animated: false)
                    self.reportSelectedCardFrame(in: collectionView)
                }
            })

            collectionView.layoutSubtreeIfNeeded()
            for indexPath in insertions {
                guard let cardItem = collectionView.item(at: indexPath),
                    let layer = cardItem.view.layer
                else { continue }
                let opacity = CASpringAnimation(keyPath: "opacity")
                opacity.mass = 1
                opacity.stiffness = 480
                opacity.damping = 34
                opacity.fromValue = Float(0)
                opacity.toValue = Float(1)
                opacity.duration = opacity.settlingDuration
                let slide = CASpringAnimation(keyPath: "transform")
                slide.mass = 1
                slide.stiffness = 400
                slide.damping = 32
                slide.fromValue = NSValue(caTransform3D: CATransform3DMakeTranslation(-26, 0, 0))
                slide.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                slide.duration = slide.settlingDuration
                layer.add(opacity, forKey: "cardInsert.opacity")
                layer.add(slide, forKey: "cardInsert.slide")
            }
            return true
        }

        // MARK: - NSCollectionViewDataSource

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            items.count
        }

        func collectionView(
            _ collectionView: NSCollectionView,
            itemForRepresentedObjectAt indexPath: IndexPath
        ) -> NSCollectionViewItem {
            let itemView = collectionView.makeItem(
                withIdentifier: ClipboardCardItem.reuseIdentifier, for: indexPath)
            guard let cardItem = itemView as? ClipboardCardItem,
                items.indices.contains(indexPath.item)
            else { return itemView }

            let entry = items[indexPath.item]
            let isHovered = (collectionView as? ClipboardShelfCollectionView)?.hoveredIndex == indexPath.item
            cardItem.cardView.configure(
                item: entry,
                index: indexPath.item,
                stackColor: activeStackColor,
                selected: entry.id == selectedID,
                hovered: isHovered,
                commandHeld: commandHeld,
                query: query,
                imageURL: store?.imageURL(for: entry),
                locale: locale,
                store: store
            )
            return cardItem
        }

        // MARK: - Interaction

        private func handleClick(at index: Int, clickCount: Int, shiftHeld: Bool) {
            guard items.indices.contains(index) else { return }
            let item = items[index]
            if clickCount >= 2 || selectedID == item.id {
                onActivate?(item, shiftHeld)
            } else {
                selectCard(at: index)
            }
        }

        private func handleSelectOnly(at index: Int) {
            selectCard(at: index)
        }

        private func handleHoldActivate(at index: Int, shiftHeld: Bool) {
            guard items.indices.contains(index) else { return }
            let item = items[index]
            selectCard(at: index)
            onActivate?(item, shiftHeld)
        }

        private func selectCard(at index: Int) {
            guard items.indices.contains(index) else { return }
            let item = items[index]
            guard selectedID != item.id else { return }
            selectedID = item.id
            if let collectionView {
                updateVisibleSelection(in: collectionView)
                reportSelectedCardFrame(in: collectionView)
            }
            onSelect?(item)
        }

        private func handleRightClick(at index: Int, windowPoint: CGPoint) {
            guard items.indices.contains(index), let collectionView else { return }
            let item = items[index]
            selectedID = item.id
            updateVisibleSelection(in: collectionView)
            reportSelectedCardFrame(in: collectionView)
            let surface = (collectionView.window as? PalettePanel)?.glassSurfaceView
            let local = surface.map { $0.convert(windowPoint, from: nil) } ?? windowPoint
            let surfaceHeight = surface?.bounds.height ?? collectionView.window?.frame.height ?? 0
            let flipped = CGPoint(x: local.x, y: max(0, surfaceHeight - local.y))
            onActions?(item, flipped)
        }

        // MARK: - Updates & Scrolling

        private func reconfigureVisibleCards(in collectionView: ClipboardShelfCollectionView) {
            for indexPath in collectionView.indexPathsForVisibleItems() {
                guard items.indices.contains(indexPath.item),
                    let cardItem = collectionView.item(at: indexPath) as? ClipboardCardItem
                else { continue }
                let entry = items[indexPath.item]
                cardItem.cardView.configure(
                    item: entry,
                    index: indexPath.item,
                    stackColor: activeStackColor,
                    selected: entry.id == selectedID,
                    hovered: collectionView.hoveredIndex == indexPath.item,
                    commandHeld: commandHeld,
                    query: query,
                    imageURL: store?.imageURL(for: entry),
                    locale: locale,
                    store: store
                )
            }
        }

        private func updateVisibleCommandBadges(
            in collectionView: ClipboardShelfCollectionView, animated: Bool
        ) {
            for indexPath in collectionView.indexPathsForVisibleItems() {
                guard let cardItem = collectionView.item(at: indexPath) as? ClipboardCardItem else { continue }
                cardItem.cardView.updateIndexBadge(
                    index: indexPath.item, commandHeld: commandHeld, animated: animated)
            }
        }

        private func updateVisibleSelection(in collectionView: ClipboardShelfCollectionView) {
            for indexPath in collectionView.indexPathsForVisibleItems() {
                guard items.indices.contains(indexPath.item),
                    let cardItem = collectionView.item(at: indexPath) as? ClipboardCardItem
                else { continue }
                cardItem.cardView.setSelected(items[indexPath.item].id == selectedID)
            }
        }

        private func applyScroll(
            _ scroll: ScrollIntent, selectedID: ClipboardItem.ID?,
            in collectionView: ClipboardShelfCollectionView
        ) {
            guard let scrollView = hostedScrollView else { return }
            let clip = scrollView.contentView
            switch scroll.kind {
            case .top:
                clip.scroll(to: .zero)
                scrollView.reflectScrolledClipView(clip)
            case .follow:
                guard let selectedID, let index = itemIndexByID[selectedID],
                    let attrs = collectionView.layoutAttributesForItem(
                        at: IndexPath(item: index, section: 0))
                else { return }
                let cardFrame = attrs.frame
                let visible = clip.bounds
                let margin: CGFloat = 15
                let contentWidth = collectionView.frame.width
                let maxX = max(0, contentWidth - visible.width)
                var targetX = visible.minX
                if index == 0 {
                    targetX = 0
                } else if cardFrame.minX - margin < visible.minX {
                    targetX = max(0, cardFrame.minX - margin)
                } else if cardFrame.maxX + margin > visible.maxX {
                    targetX = min(maxX, cardFrame.maxX + margin - visible.width)
                }
                if abs(targetX - visible.minX) > 0.5 {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
                        ctx.timingFunction = Theme.Motion.springTiming
                        clip.animator().setBoundsOrigin(NSPoint(x: targetX, y: 0))
                    }
                    scrollView.reflectScrolledClipView(clip)
                }
            }
        }

        private func boundsChanged() {
            guard let scrollView = hostedScrollView, let collectionView else { return }
            let originX = scrollView.contentView.bounds.minX
            if abs(originX - lastBoundsOriginX) > 0.5 {
                scrollingRight = originX > lastBoundsOriginX
                lastBoundsOriginX = originX
            }
            let visibleWidth = scrollView.contentView.bounds.width
            let contentWidth = collectionView.frame.width
            if !items.isEmpty, contentWidth - (originX + visibleWidth) < visibleWidth {
                onLoadMore?()
            }
            queueThumbnailPrefetch()
            reportSelectedCardFrame(in: collectionView)
        }

        private func reportSelectedCardFrame(in collectionView: ClipboardShelfCollectionView) {
            guard let selectedID, let index = itemIndexByID[selectedID],
                let window = collectionView.window,
                let attrs = collectionView.layoutAttributesForItem(at: IndexPath(item: index, section: 0))
            else { return }
            let surface = (window as? PalettePanel)?.glassSurfaceView
            let inSurface = collectionView.convert(attrs.frame, to: surface)
            let surfaceHeight = surface?.bounds.height ?? window.frame.height
            let flipped = CGRect(
                x: inSurface.minX,
                y: surfaceHeight - inSurface.maxY,
                width: inSurface.width,
                height: inSurface.height)
            guard abs(flipped.minX - lastReportedFrame.minX) > 1
                || abs(flipped.minY - lastReportedFrame.minY) > 1
                || abs(flipped.width - lastReportedFrame.width) > 1
            else { return }
            lastReportedFrame = flipped
            onSelectedFrameChange?(flipped)
        }

        private func cascadeVisibleCards(in collectionView: ClipboardShelfCollectionView, advancing: Bool) {
            collectionView.layoutSubtreeIfNeeded()
            let visible = collectionView.indexPathsForVisibleItems().sorted { $0.item < $1.item }
            let shiftX: CGFloat = advancing ? 16 : -16
            for (step, indexPath) in visible.prefix(8).enumerated() {
                guard let cardItem = collectionView.item(at: indexPath) else { continue }
                cardItem.view.layoutSubtreeIfNeeded()
                guard let layer = cardItem.view.layer else { continue }
                layer.removeAllAnimations()
                let delay = Double(step) * 0.012
                let start = CATransform3DMakeTranslation(shiftX, 0, 0)
                let opacity = CASpringAnimation(keyPath: "opacity")
                opacity.mass = 1
                opacity.stiffness = 620
                opacity.damping = 40
                opacity.fromValue = Float(0)
                opacity.toValue = Float(1)
                opacity.duration = opacity.settlingDuration
                let transform = CASpringAnimation(keyPath: "transform")
                transform.mass = 1
                transform.stiffness = 460
                transform.damping = 34
                transform.fromValue = NSValue(caTransform3D: start)
                transform.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                transform.duration = transform.settlingDuration
                if delay > 0 {
                    let begin = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
                    opacity.beginTime = begin
                    opacity.fillMode = .backwards
                    transform.beginTime = begin
                    transform.fillMode = .backwards
                }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.opacity = 1
                layer.transform = CATransform3DIdentity
                layer.add(opacity, forKey: "cardCascade.opacity")
                layer.add(transform, forKey: "cardCascade.transform")
                CATransaction.commit()
            }
        }

        private func refreshVisibleThumbnails() {
            guard let collectionView, collectionView.window?.isVisible == true else { return }
            for indexPath in collectionView.indexPathsForVisibleItems() {
                guard items.indices.contains(indexPath.item),
                    let cardItem = collectionView.item(at: indexPath) as? ClipboardCardItem
                else { continue }
                let item = items[indexPath.item]
                guard item.hasImagePreview else { continue }
                cardItem.cardView.refreshThumbnail(
                    item: item, imageURL: store?.imageURL(for: item), store: store)
            }
        }

        private func queueThumbnailPrefetch() {
            guard !thumbnailPrefetchStopped, !thumbnailPrefetchQueued else { return }
            thumbnailPrefetchQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.thumbnailPrefetchQueued = false
                guard !self.thumbnailPrefetchStopped, let collectionView = self.collectionView,
                    collectionView.window?.isVisible == true
                else { self.thumbnailPrefetcher.cancel(); return }
                let visibleIndices = collectionView.indexPathsForVisibleItems().map(\.item)
                guard let first = visibleIndices.min(), let last = visibleIndices.max() else {
                    self.thumbnailPrefetcher.cancel()
                    return
                }
                let start = max(0, first - (self.scrollingRight ? 2 : 8))
                let end = min(self.items.count, last + (self.scrollingRight ? 9 : 3))
                let visibleSet = Set(visibleIndices)
                let urls = (start..<end).compactMap { idx -> URL? in
                    guard !visibleSet.contains(idx), self.items[idx].hasImagePreview else { return nil }
                    return self.store?.imageURL(for: self.items[idx])
                }
                self.thumbnailPrefetcher.update(Array(urls.prefix(12)))
            }
        }

        func stop() {
            boundsToken = nil
            fileDidChangeToken = nil
            onSelect = nil
            onActivate = nil
            onActions = nil
            onSelectedFrameChange = nil
            onLoadMore = nil
            thumbnailPrefetchStopped = true
            thumbnailPrefetcher.cancel()
        }
    }
}

// MARK: - Horizontal Shelf Scroll View (maps vertical mouse wheel seamlessly to horizontal scroll)

final class ClipboardShelfScrollView: NSScrollView {
    override var hasHorizontalScroller: Bool {
        get { false }
        set { super.hasHorizontalScroller = false }
    }

    override var hasVerticalScroller: Bool {
        get { false }
        set { super.hasVerticalScroller = false }
    }

    override func tile() {
        super.tile()
        if let h = horizontalScroller {
            h.isHidden = true
            h.alphaValue = 0
        }
        if let v = verticalScroller {
            v.isHidden = true
            v.alphaValue = 0
        }
    }

    override func scrollWheel(with event: NSEvent) {
        (documentView as? ClipboardShelfCollectionView)?.cancelActiveHold()
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        // Translate vertical mouse-wheel scrolling (or strongly vertical trackpad drags) into
        // horizontal card scrolling so users can browse cards effortlessly with any input device.
        if abs(dy) > abs(dx) && abs(dy) > 0.1 {
            let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
            let delta = -dy * multiplier
            let clip = contentView
            let maxX = max(0, (documentView?.frame.width ?? 0) - clip.bounds.width)
            let nextX = min(max(0, clip.bounds.minX + delta), maxX)
            clip.scroll(to: NSPoint(x: nextX, y: 0))
            reflectScrolledClipView(clip)
            return
        }
        super.scrollWheel(with: event)
    }
}

// MARK: - Collection View with Click, Right-Click & Hover Handling

final class ClipboardShelfCollectionView: NSCollectionView, PaletteHoverHandling {
    private struct ActiveHold {
        let index: Int
        weak var cardView: ClipboardCardView?
        let startPoint: NSPoint
        let shiftHeld: Bool
        let graceWorkItem: DispatchWorkItem
        let completeWorkItem: DispatchWorkItem
    }

    // 180ms grace stays cleanly above normal mouse/trackpad clicks (~80–155ms) so single clicks
    // never flash the hold ring; 340ms fill gives a crisp ~0.52s total hold-to-paste rhythm.
    private static let holdGraceDelay: TimeInterval = 0.18
    private static let holdFillDuration: TimeInterval = 0.34
    private static let holdCancelDragDistance: CGFloat = 12

    var interactionEnabled = true
    var holdToPaste = false
    var onClickIndex: ((Int, Int, Bool) -> Void)?
    var onSelectIndex: ((Int) -> Void)?
    var onHoldActivateIndex: ((Int, Bool) -> Void)?
    var onRightClickIndex: ((Int, CGPoint) -> Void)?
    private(set) var hoveredIndex: Int = -1
    private var activeHold: ActiveHold?

    override var acceptsFirstResponder: Bool { false }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { cancelActiveHold() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? PalettePanel)?.registerHoverHandler(self)
    }

    func clearHover() {
        updateHover(-1)
    }

    func cancelActiveHold() {
        guard let hold = activeHold else { return }
        activeHold = nil
        hold.graceWorkItem.cancel()
        hold.completeWorkItem.cancel()
        hold.cardView?.cancelHoldProgress()
    }

    override func mouseMoved(with event: NSEvent) {
        guard interactionEnabled, (window as? PalettePanel)?.allowsHoverSelection != false else {
            clearHover()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(point),
            let indexPath = indexPathForItem(at: point)
        else {
            clearHover()
            return
        }
        updateHover(indexPath.item)
    }

    private func updateHover(_ next: Int) {
        guard hoveredIndex != next else { return }
        let previous = hoveredIndex
        hoveredIndex = next
        if previous >= 0, let card = item(at: IndexPath(item: previous, section: 0)) as? ClipboardCardItem {
            card.cardView.setHovered(false)
        }
        if next >= 0, let card = item(at: IndexPath(item: next, section: 0)) as? ClipboardCardItem {
            card.cardView.setHovered(true)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard interactionEnabled else { return }
        if event.modifierFlags.contains(.control) {
            cancelActiveHold()
            rightMouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        guard let indexPath = indexPathForItem(at: point) else {
            cancelActiveHold()
            return
        }
        let shiftHeld = event.modifierFlags.contains(.shift)
        guard holdToPaste else {
            onClickIndex?(indexPath.item, event.clickCount, shiftHeld)
            return
        }

        cancelActiveHold()
        onSelectIndex?(indexPath.item)
        guard let card = item(at: indexPath) as? ClipboardCardItem else { return }
        let cardView = card.cardView
        let targetIndex = indexPath.item

        let grace = DispatchWorkItem { [weak self, weak cardView] in
            guard let self, self.activeHold?.index == targetIndex, let cardView else { return }
            cardView.beginHoldProgress(duration: Self.holdFillDuration)
        }
        let complete = DispatchWorkItem { [weak self, weak cardView] in
            guard let self, let hold = self.activeHold, hold.index == targetIndex else { return }
            self.activeHold = nil
            cardView?.completeHoldProgress()
            let keepingOpen = hold.shiftHeld || NSEvent.modifierFlags.contains(.shift)
            self.onHoldActivateIndex?(targetIndex, keepingOpen)
        }

        activeHold = ActiveHold(
            index: targetIndex,
            cardView: cardView,
            startPoint: point,
            shiftHeld: shiftHeld,
            graceWorkItem: grace,
            completeWorkItem: complete)

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdGraceDelay, execute: grace)
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.holdGraceDelay + Self.holdFillDuration,
            execute: complete)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let hold = activeHold else {
            super.mouseDragged(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let moved = hypot(point.x - hold.startPoint.x, point.y - hold.startPoint.y)
        let insideSameCard = indexPathForItem(at: point)?.item == hold.index
        if moved > Self.holdCancelDragDistance || !insideSameCard {
            cancelActiveHold()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if activeHold != nil {
            cancelActiveHold()
            return
        }
        super.mouseUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        cancelActiveHold()
        guard interactionEnabled else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard let indexPath = indexPathForItem(at: point) else { return }
        onRightClickIndex?(indexPath.item, event.locationInWindow)
    }
}
