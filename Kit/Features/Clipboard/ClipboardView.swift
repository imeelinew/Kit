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
    let selectedIDs: Set<ClipboardItem.ID>
    let commandHeld: Bool
    let holdToPaste: Bool
    let pasteFlashEvent: PaletteViewModel.PasteFlashEvent?
    let query: String
    let scroll: ScrollIntent
    let interactionEnabled: Bool
    let store: ClipboardStore
    let onSelect: (ClipboardItem) -> Void
    let onToggleSelect: (ClipboardItem) -> Void
    let onExtendSelect: (ClipboardItem) -> Void
    let onActivate: (ClipboardItem, Bool) -> Void
    let onActions: (ClipboardItem, CGPoint) -> Void
    let onSelectedFrameChange: (CGRect) -> Void
    let onRegisterSnapshotProvider: (((ClipboardItem.ID) -> (image: NSImage, frameInSurface: CGRect)?)?) -> Void
    let onExternalDragCompleted: ([ClipboardItem.ID]) -> Void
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
            selectedIDs: selectedIDs,
            commandHeld: commandHeld,
            holdToPaste: holdToPaste,
            pasteFlashEvent: pasteFlashEvent,
            query: query,
            scroll: scroll,
            interactionEnabled: interactionEnabled,
            locale: context.environment.locale,
            store: store,
            onSelect: onSelect,
            onToggleSelect: onToggleSelect,
            onExtendSelect: onExtendSelect,
            onActivate: onActivate,
            onActions: onActions,
            onSelectedFrameChange: onSelectedFrameChange,
            onRegisterSnapshotProvider: onRegisterSnapshotProvider,
            onExternalDragCompleted: onExternalDragCompleted,
            onLoadMore: onLoadMore
        )
    }

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
        private var items: [ClipboardItem] = []
        private var itemIndexByID: [ClipboardItem.ID: Int] = [:]
        private var selectedID: ClipboardItem.ID?
        private var selectedIDs: Set<ClipboardItem.ID> = []
        private var commandHeld = false
        private var query = ""
        private var locale = Locale.current
        private var activeStackColor: ClipboardStackColor?
        private weak var store: ClipboardStore?
        private var onSelect: ((ClipboardItem) -> Void)?
        private var onToggleSelect: ((ClipboardItem) -> Void)?
        private var onExtendSelect: ((ClipboardItem) -> Void)?
        private var onActivate: ((ClipboardItem, Bool) -> Void)?
        private var onActions: ((ClipboardItem, CGPoint) -> Void)?
        private var onSelectedFrameChange: ((CGRect) -> Void)?
        private var onRegisterSnapshotProvider: ((((ClipboardItem.ID) -> (image: NSImage, frameInSurface: CGRect)?)?) -> Void)?
        private var onExternalDragCompleted: (([ClipboardItem.ID]) -> Void)?
        private var onLoadMore: (() -> Void)?

        private weak var hostedScrollView: ClipboardShelfScrollView?
        private var boundsToken: NotificationToken?
        private var fileDidChangeToken: NotificationToken?
        private var lastResultsGeneration: UInt64?
        private var draggingItemIDs: Set<ClipboardItem.ID> = []
        private var lastKindFilter: ClipboardKindFilter?
        private var lastStackFilter: ClipboardStack.ID?
        private var lastStackColor: ClipboardStackColor?
        private var lastPasteFlashNonce: UInt64?
        private var lastScroll: ScrollIntent?
        private var lastReportedFrame: CGRect = .zero
        private var lastBoundsOriginX: CGFloat = 0
        private var scrollingRight = true
        private let thumbnailPrefetcher = ImageThumbnail.CardThumbnailPrefetcher()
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

            collectionView.onClickIndex = { [weak self] index, clickCount, wasAlreadySingleSelected in
                self?.handleClick(
                    at: index, clickCount: clickCount,
                    wasAlreadySingleSelected: wasAlreadySingleSelected)
            }
            collectionView.onSelectIndex = { [weak self] index in
                self?.handleSelectOnly(at: index)
            }
            collectionView.onCommandClickIndex = { [weak self] index in
                self?.handleCommandClick(at: index)
            }
            collectionView.onShiftClickIndex = { [weak self] index in
                self?.handleShiftClick(at: index)
            }
            collectionView.selectionStateForIndex = { [weak self] index in
                guard let self, self.items.indices.contains(index) else { return (false, 0) }
                let id = self.items[index].id
                return (self.selectedIDs.contains(id), self.selectedIDs.count)
            }
            collectionView.onHoldActivateIndex = { [weak self] index, keepingOpen in
                self?.handleHoldActivate(at: index, keepingOpen: keepingOpen)
            }
            collectionView.onRightClickIndex = { [weak self] index, windowPoint in
                self?.handleRightClick(at: index, windowPoint: windowPoint)
            }
            collectionView.dragPayloadForIndex = { [weak self] index in
                self?.makeDragPayload(at: index)
            }
            collectionView.onExternalDragCompleted = { [weak self] itemIDs in
                self?.onExternalDragCompleted?(itemIDs)
            }
            collectionView.onDraggingItemIDsChanged = { [weak self] itemIDs, animated in
                self?.updateDraggingItemIDs(itemIDs, animated: animated)
            }
            collectionView.cardSurfaceWindowRectForID = { [weak self] itemID in
                self?.cardSurfaceWindowRect(for: itemID)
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
            selectedID: ClipboardItem.ID?, selectedIDs: Set<ClipboardItem.ID>,
            commandHeld: Bool, holdToPaste: Bool,
            pasteFlashEvent: PaletteViewModel.PasteFlashEvent?,
            query: String,
            scroll: ScrollIntent, interactionEnabled: Bool, locale: Locale, store: ClipboardStore,
            onSelect: @escaping (ClipboardItem) -> Void,
            onToggleSelect: @escaping (ClipboardItem) -> Void,
            onExtendSelect: @escaping (ClipboardItem) -> Void,
            onActivate: @escaping (ClipboardItem, Bool) -> Void,
            onActions: @escaping (ClipboardItem, CGPoint) -> Void,
            onSelectedFrameChange: @escaping (CGRect) -> Void,
            onRegisterSnapshotProvider: @escaping (((ClipboardItem.ID) -> (image: NSImage, frameInSurface: CGRect)?)?) -> Void,
            onExternalDragCompleted: @escaping ([ClipboardItem.ID]) -> Void,
            onLoadMore: @escaping () -> Void
        ) {
            guard let collectionView else { return }
            self.store = store
            self.onSelect = onSelect
            self.onToggleSelect = onToggleSelect
            self.onExtendSelect = onExtendSelect
            self.onActivate = onActivate
            self.onActions = onActions
            self.onSelectedFrameChange = onSelectedFrameChange
            self.onRegisterSnapshotProvider = onRegisterSnapshotProvider
            self.onExternalDragCompleted = onExternalDragCompleted
            self.onLoadMore = onLoadMore
            onRegisterSnapshotProvider { [weak self] itemID in
                self?.snapshotAndFrame(for: itemID)
            }
            collectionView.interactionEnabled = interactionEnabled
            collectionView.holdToPaste = holdToPaste
            if !interactionEnabled || !holdToPaste {
                collectionView.cancelActiveHold()
            }

            let resultsChanged = lastResultsGeneration != resultsGeneration
            let stackColorChanged = lastStackColor != activeStackColor
            let queryChanged = self.query != query
            let appearanceChanged = queryChanged || self.locale != locale || stackColorChanged
            let stackChanged = lastResultsGeneration != nil && lastStackFilter != resultsStackFilter
            let kindChanged = lastKindFilter != nil && lastKindFilter != resultsKindFilter
            let selectionChanged = self.selectedID != selectedID || self.selectedIDs != selectedIDs
            let commandChanged = self.commandHeld != commandHeld

            self.query = query
            self.locale = locale
            self.activeStackColor = activeStackColor
            self.selectedID = selectedID
            self.selectedIDs = selectedIDs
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
                let canAnimateIncremental = !kindChanged && !queryChanged
                    && !previousItems.isEmpty && !results.isEmpty
                    && collectionView.window?.isVisible == true && !reduceMotion
                if stackChanged {
                    reloadStack(
                        in: collectionView, scroll: scroll,
                        advancing: resultsStackAdvances, reduceMotion: reduceMotion)
                } else if !canAnimateIncremental || !applyIncrementalUpdate(
                    from: previousItems, to: results, in: collectionView)
                {
                    collectionView.reloadData()
                    if kindChanged && !reduceMotion {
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

            if let pasteFlashEvent, lastPasteFlashNonce != pasteFlashEvent.nonce {
                lastPasteFlashNonce = pasteFlashEvent.nonce
                for itemID in pasteFlashEvent.itemIDs {
                    if let index = itemIndexByID[itemID],
                        let cardItem = collectionView.item(at: IndexPath(item: index, section: 0)) as? ClipboardCardItem
                    {
                        cardItem.cardView.flashPasteConfirmation()
                    }
                }
            } else if pasteFlashEvent == nil {
                lastPasteFlashNonce = nil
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
                selected: selectedIDs.contains(entry.id),
                hovered: isHovered,
                commandHeld: commandHeld,
                query: query,
                imageURL: store?.imageURL(for: entry),
                locale: locale,
                store: store
            )
            cardItem.cardView.setDraggedOut(draggingItemIDs.contains(entry.id), animated: false)
            return cardItem
        }

        // MARK: - Interaction

        private func handleClick(
            at index: Int, clickCount: Int, wasAlreadySingleSelected: Bool
        ) {
            guard items.indices.contains(index) else { return }
            let item = items[index]
            if clickCount >= 2 || wasAlreadySingleSelected {
                onActivate?(item, false)
            } else {
                selectCard(at: index)
            }
        }

        private func handleCommandClick(at index: Int) {
            guard items.indices.contains(index) else { return }
            onToggleSelect?(items[index])
        }

        private func handleShiftClick(at index: Int) {
            guard items.indices.contains(index) else { return }
            onExtendSelect?(items[index])
        }

        private func snapshotAndFrame(
            for itemID: ClipboardItem.ID
        ) -> (image: NSImage, frameInSurface: CGRect)? {
            guard let collectionView, let index = itemIndexByID[itemID],
                let cardItem = collectionView.item(at: IndexPath(item: index, section: 0)) as? ClipboardCardItem,
                let image = cardItem.cardView.snapshotImage()
            else { return nil }
            let surface = (collectionView.window as? PalettePanel)?.glassSurfaceView
            let frame = cardItem.cardView.cardSurfaceFrame(in: surface)
            guard !frame.isEmpty else { return nil }
            return (image, frame)
        }

        private func cardSurfaceWindowRect(for itemID: ClipboardItem.ID) -> CGRect? {
            guard let collectionView, let index = itemIndexByID[itemID],
                let cardItem = collectionView.item(at: IndexPath(item: index, section: 0)) as? ClipboardCardItem
            else { return nil }
            let rect = cardItem.cardView.cardSurfaceFrame(in: nil)
            return rect.isEmpty ? nil : rect
        }

        private func makeDragPayload(at index: Int) -> ClipboardCardDragPayload? {
            guard items.indices.contains(index), let collectionView,
                let cardItem = collectionView.item(at: IndexPath(item: index, section: 0)) as? ClipboardCardItem
            else { return nil }
            let primaryItem = items[index]
            let dragItems: [ClipboardItem] = if selectedIDs.contains(primaryItem.id), selectedIDs.count > 1 {
                items.filter { selectedIDs.contains($0.id) }
            } else {
                [primaryItem]
            }

            var writers: [NSPasteboardItem] = []
            var transferredIDs: [ClipboardItem.ID] = []
            if dragItems.count > 1, let joined = Paster.joinedText(dragItems) {
                let writer = NSPasteboardItem()
                guard writer.setString(joined.text, forType: .string) else { return nil }
                writers.append(writer)
                transferredIDs = joined.ids
            } else {
                for entry in dragItems {
                    guard let writer = makeSinglePasteboardItem(for: entry) else { continue }
                    writers.append(writer)
                    transferredIDs.append(entry.id)
                }
            }
            guard !writers.isEmpty else { return nil }

            let preview = cardItem.cardView.snapshotImage()
            let cardFrameInCollection = cardItem.cardView.convert(
                cardItem.cardView.bounds, to: collectionView)
            let cardSurfaceWindowRect = cardItem.cardView.cardSurfaceFrame(in: nil)
            return ClipboardCardDragPayload(
                primaryItemID: primaryItem.id,
                itemIDs: dragItems.map(\.id),
                pasteboardItems: writers,
                transferredIDs: transferredIDs,
                previewImage: preview,
                cardFrameInCollection: cardFrameInCollection,
                cardSurfaceWindowRect: cardSurfaceWindowRect)
        }

        private func makeSinglePasteboardItem(for item: ClipboardItem) -> NSPasteboardItem? {
            let pasteboardItem = NSPasteboardItem()
            if item.hasImagePreview, let imageURL = store?.imageURL(for: item),
                FileManager.default.fileExists(atPath: imageURL.path)
            {
                guard pasteboardItem.setString(imageURL.absoluteString, forType: .fileURL) else { return nil }
                if let data = try? Data(contentsOf: imageURL, options: [.mappedIfSafe]) {
                    pasteboardItem.setData(data, forType: .png)
                }
                return pasteboardItem
            } else if let text = item.text, !text.isEmpty {
                guard pasteboardItem.setString(text, forType: .string) else { return nil }
                if item.kind == .link,
                    let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                    url.scheme != nil
                {
                    pasteboardItem.setString(url.absoluteString, forType: .URL)
                } else if item.kind == .path,
                    let fileURL = ClipboardTextClassifier.fileURL(for: text),
                    FileManager.default.fileExists(atPath: fileURL.path)
                {
                    pasteboardItem.setString(fileURL.absoluteString, forType: .fileURL)
                }
                return pasteboardItem
            }
            return nil
        }

        private func handleSelectOnly(at index: Int) {
            selectCard(at: index)
        }

        private func handleHoldActivate(at index: Int, keepingOpen: Bool) {
            guard items.indices.contains(index) else { return }
            let item = items[index]
            if !selectedIDs.contains(item.id) {
                selectCard(at: index)
            }
            onActivate?(item, keepingOpen)
        }

        private func selectCard(at index: Int) {
            guard items.indices.contains(index) else { return }
            let item = items[index]
            guard selectedID != item.id || selectedIDs != [item.id] else { return }
            selectedID = item.id
            selectedIDs = [item.id]
            if let collectionView {
                updateVisibleSelection(in: collectionView)
                reportSelectedCardFrame(in: collectionView)
            }
            onSelect?(item)
        }

        private func handleRightClick(at index: Int, windowPoint: CGPoint) {
            guard items.indices.contains(index), let collectionView else { return }
            let item = items[index]
            if !selectedIDs.contains(item.id) {
                selectedID = item.id
                selectedIDs = [item.id]
                updateVisibleSelection(in: collectionView)
                reportSelectedCardFrame(in: collectionView)
            }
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
                    selected: selectedIDs.contains(entry.id),
                    hovered: collectionView.hoveredIndex == indexPath.item,
                    commandHeld: commandHeld,
                    query: query,
                    imageURL: store?.imageURL(for: entry),
                    locale: locale,
                    store: store
                )
                cardItem.cardView.setDraggedOut(draggingItemIDs.contains(entry.id), animated: false)
            }
        }

        private func updateDraggingItemIDs(_ ids: Set<ClipboardItem.ID>, animated: Bool) {
            guard draggingItemIDs != ids else { return }
            draggingItemIDs = ids
            guard let collectionView else { return }
            for indexPath in collectionView.indexPathsForVisibleItems() {
                guard items.indices.contains(indexPath.item),
                    let cardItem = collectionView.item(at: indexPath) as? ClipboardCardItem
                else { continue }
                let entry = items[indexPath.item]
                cardItem.cardView.setDraggedOut(ids.contains(entry.id), animated: animated)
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
                cardItem.cardView.setSelected(selectedIDs.contains(items[indexPath.item].id))
            }
        }

        private func applyScroll(
            _ scroll: ScrollIntent, selectedID: ClipboardItem.ID?,
            in collectionView: ClipboardShelfCollectionView
        ) {
            guard let scrollView = hostedScrollView else { return }
            let clip = scrollView.contentView
            switch scroll.kind {
            case .leading:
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

        private func reloadStack(
            in collectionView: ClipboardShelfCollectionView, scroll: ScrollIntent,
            advancing: Bool, reduceMotion: Bool
        ) {
            // Commit the new cards and their scroll position together, fully opaque from frame one.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            collectionView.reloadData()
            lastScroll = scroll
            applyScroll(scroll, selectedID: selectedID, in: collectionView)
            collectionView.layoutSubtreeIfNeeded()

            let slide = reduceMotion ? nil : cardSlide(advancing: advancing)
            for card in collectionView.visibleItems() {
                card.view.layoutSubtreeIfNeeded()
                guard let layer = card.view.layer else { continue }
                layer.removeAllAnimations()
                layer.opacity = 1
                layer.transform = CATransform3DIdentity
                if let slide { layer.add(slide, forKey: "stack.slide") }
            }
        }

        private func cardSlide(advancing: Bool) -> CASpringAnimation {
            let slide = CASpringAnimation(keyPath: "transform")
            slide.stiffness = 460
            slide.damping = 34
            slide.fromValue = NSValue(caTransform3D: CATransform3DMakeTranslation(advancing ? 16 : -16, 0, 0))
            slide.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            slide.duration = slide.settlingDuration
            return slide
        }

        private func cascadeVisibleCards(in collectionView: ClipboardShelfCollectionView, advancing: Bool) {
            collectionView.layoutSubtreeIfNeeded()
            let visible = collectionView.indexPathsForVisibleItems().sorted { $0.item < $1.item }
            for (step, indexPath) in visible.prefix(8).enumerated() {
                guard let cardItem = collectionView.item(at: indexPath) else { continue }
                cardItem.view.layoutSubtreeIfNeeded()
                guard let layer = cardItem.view.layer else { continue }
                layer.removeAllAnimations()
                let delay = Double(step) * 0.012
                let opacity = CASpringAnimation(keyPath: "opacity")
                opacity.mass = 1
                opacity.stiffness = 620
                opacity.damping = 40
                opacity.fromValue = Float(0)
                opacity.toValue = Float(1)
                opacity.duration = opacity.settlingDuration
                let transform = cardSlide(advancing: advancing)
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
            onRegisterSnapshotProvider?(nil)
            onRegisterSnapshotProvider = nil
            onSelect = nil
            onToggleSelect = nil
            onExtendSelect = nil
            onActivate = nil
            onActions = nil
            onSelectedFrameChange = nil
            onExternalDragCompleted = nil
            onLoadMore = nil
            draggingItemIDs.removeAll()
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

// MARK: - Collection View with Click, Hold, Drag-Out Paste & Right-Click Handling

struct ClipboardCardDragPayload {
    let primaryItemID: ClipboardItem.ID
    let itemIDs: [ClipboardItem.ID]
    let pasteboardItems: [NSPasteboardItem]
    let transferredIDs: [ClipboardItem.ID]
    let previewImage: NSImage?
    let cardFrameInCollection: CGRect
    let cardSurfaceWindowRect: CGRect
}

final class ClipboardShelfCollectionView: NSCollectionView, PaletteHoverHandling {
    private struct ActiveDragSession {
        let primaryItemID: ClipboardItem.ID
        let itemIDs: [ClipboardItem.ID]
        let previewImage: NSImage?
        let previewSize: NSSize
        let fallbackSurfaceWindowRect: CGRect
    }
    private struct ActiveHold {
        let index: Int
        weak var cardView: ClipboardCardView?
        let startPoint: NSPoint
        let shiftHeld: Bool
        let graceWorkItem: DispatchWorkItem
        let completeWorkItem: DispatchWorkItem
    }

    private struct PendingPointer {
        let index: Int
        let startPoint: NSPoint
        let clickCount: Int
        let wasAlreadySingleSelected: Bool
        let shiftHeld: Bool
        let downEvent: NSEvent
    }

    // 180ms grace stays cleanly above normal mouse/trackpad clicks (~80–155ms) so single clicks
    // never flash the hold ring; 340ms fill gives a crisp ~0.52s total hold-to-paste rhythm.
    private static let holdGraceDelay: TimeInterval = 0.18
    private static let holdFillDuration: TimeInterval = 0.34
    private static let dragStartDistance: CGFloat = 7
    private static let holdDragStartDistance: CGFloat = 9

    var interactionEnabled = true
    var holdToPaste = false
    var onClickIndex: ((Int, Int, Bool) -> Void)?
    var onSelectIndex: ((Int) -> Void)?
    var onCommandClickIndex: ((Int) -> Void)?
    var onShiftClickIndex: ((Int) -> Void)?
    var selectionStateForIndex: ((Int) -> (isSelected: Bool, count: Int))?
    var onHoldActivateIndex: ((Int, Bool) -> Void)?
    var onRightClickIndex: ((Int, CGPoint) -> Void)?
    var dragPayloadForIndex: ((Int) -> ClipboardCardDragPayload?)?
    var onExternalDragCompleted: (([ClipboardItem.ID]) -> Void)?
    var onDraggingItemIDsChanged: ((Set<ClipboardItem.ID>, Bool) -> Void)?
    var cardSurfaceWindowRectForID: ((ClipboardItem.ID) -> CGRect?)?
    private(set) var hoveredIndex: Int = -1
    private var activeHold: ActiveHold?
    private var pendingPointer: PendingPointer?
    private var activeDrag: ActiveDragSession?
    private var didRetreatForExternalDrag = false
    private var returnOverlayPanel: NSPanel?
    private var returnAnimationGeneration: UInt64 = 0

    override var acceptsFirstResponder: Bool { false }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            cancelActiveHold()
            cancelReturnAnimation(restoreSources: true)
            pendingPointer = nil
        }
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
            pendingPointer = nil
            rightMouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        guard let indexPath = indexPathForItem(at: point) else {
            cancelActiveHold()
            pendingPointer = nil
            return
        }
        let modifiers = event.modifierFlags
        let targetIndex = indexPath.item

        cancelActiveHold()

        // `⌘ + Click`: non-contiguous multi-select toggle.
        if modifiers.contains(.command) {
            pendingPointer = nil
            onCommandClickIndex?(targetIndex)
            return
        }

        let shiftHeld = modifiers.contains(.shift)

        // `⇧ + Click` in click mode: immediate contiguous range selection from the anchor card.
        // In hold-to-paste mode, defer range selection to mouseUp so `⇧ + Hold` can paste & keep open.
        if shiftHeld && !holdToPaste {
            pendingPointer = nil
            onShiftClickIndex?(targetIndex)
            return
        }

        let state = selectionStateForIndex?(targetIndex) ?? (isSelected: false, count: 0)
        let wasAlreadySingleSelected = state.isSelected && state.count == 1
        // Preserve multi-selection on mouseDown when grabbing an already-selected card so users
        // can drag all selected cards out together; a non-dragged mouseUp collapses to single select.
        if !shiftHeld && !(state.isSelected && state.count > 1) {
            onSelectIndex?(targetIndex)
        }
        pendingPointer = PendingPointer(
            index: targetIndex,
            startPoint: point,
            clickCount: event.clickCount,
            wasAlreadySingleSelected: wasAlreadySingleSelected,
            shiftHeld: shiftHeld,
            downEvent: event)

        guard holdToPaste else { return }

        guard let card = item(at: indexPath) as? ClipboardCardItem else { return }
        let cardView = card.cardView

        let grace = DispatchWorkItem { [weak self, weak cardView] in
            guard let self, self.activeHold?.index == targetIndex, let cardView else { return }
            cardView.beginHoldProgress(duration: Self.holdFillDuration)
        }
        let complete = DispatchWorkItem { [weak self, weak cardView] in
            guard let self, let hold = self.activeHold, hold.index == targetIndex else { return }
            self.activeHold = nil
            self.pendingPointer = nil
            let keepingOpen = hold.shiftHeld || NSEvent.modifierFlags.contains(.shift)
            cardView?.completeHoldProgress()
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
        guard let pending = pendingPointer else {
            super.mouseDragged(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let moved = hypot(point.x - pending.startPoint.x, point.y - pending.startPoint.y)
        let threshold = holdToPaste ? Self.holdDragStartDistance : Self.dragStartDistance
        guard moved >= threshold else { return }

        cancelActiveHold()
        pendingPointer = nil
        startCardDrag(at: pending.index, startPoint: pending.startPoint, event: pending.downEvent)
    }

    override func mouseUp(with event: NSEvent) {
        let pending = pendingPointer
        pendingPointer = nil
        if activeHold != nil {
            cancelActiveHold()
            if let pending {
                let point = convert(event.locationInWindow, from: nil)
                if indexPathForItem(at: point)?.item == pending.index {
                    if pending.shiftHeld {
                        onShiftClickIndex?(pending.index)
                    } else {
                        let state = selectionStateForIndex?(pending.index) ?? (isSelected: false, count: 0)
                        if state.isSelected && state.count > 1 {
                            onSelectIndex?(pending.index)
                        }
                    }
                }
            }
            return
        }
        if !holdToPaste, let pending {
            let point = convert(event.locationInWindow, from: nil)
            if indexPathForItem(at: point)?.item == pending.index {
                onClickIndex?(pending.index, pending.clickCount, pending.wasAlreadySingleSelected)
            }
            return
        }
        super.mouseUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        cancelActiveHold()
        pendingPointer = nil
        guard interactionEnabled else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard let indexPath = indexPathForItem(at: point) else { return }
        onRightClickIndex?(indexPath.item, event.locationInWindow)
    }

    // MARK: - NSDraggingSource

    private func startCardDrag(at index: Int, startPoint: NSPoint, event: NSEvent) {
        cancelReturnAnimation(restoreSources: true)
        guard let payload = dragPayloadForIndex?(index), !payload.pasteboardItems.isEmpty else { return }
        let previewScale: CGFloat = 0.64
        let rawSize = payload.previewImage?.size ?? NSSize(width: Theme.Size.cardWidth, height: Theme.Size.cardHeight)
        let previewSize = NSSize(
            width: (rawSize.width * previewScale).rounded(),
            height: (rawSize.height * previewScale).rounded())
        let dragImage = Self.styledDragPreview(
            from: payload.previewImage, size: previewSize, badgeCount: payload.itemIDs.count)
        let dragFrame = NSRect(
            x: startPoint.x - dragImage.size.width / 2,
            y: startPoint.y - dragImage.size.height / 2,
            width: dragImage.size.width,
            height: dragImage.size.height)

        let draggingItems = payload.pasteboardItems.enumerated().map { idx, pbItem -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: pbItem)
            item.setDraggingFrame(dragFrame, contents: idx == 0 ? dragImage : nil)
            return item
        }

        activeDrag = ActiveDragSession(
            primaryItemID: payload.primaryItemID,
            itemIDs: payload.transferredIDs,
            previewImage: payload.previewImage,
            previewSize: previewSize,
            fallbackSurfaceWindowRect: payload.cardSurfaceWindowRect)
        didRetreatForExternalDrag = false
        (window as? PalettePanel)?.isDraggingCard = true
        onDraggingItemIDsChanged?(Set(payload.itemIDs), true)

        let session = beginDraggingSession(with: draggingItems, event: event, source: self)
        // We drive our own seamless 0.64× -> 1.0× return-to-slot animation on cancel so the
        // card expands straight back into its exact slot with zero ghosting or offset snap.
        session.animatesToStartingPositionsOnCancelOrFail = false
        session.draggingFormation = .pile
    }

    override func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        switch context {
        case .withinApplication: []
        case .outsideApplication: .copy
        @unknown default: .copy
        }
    }

    override func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        guard let panel = window as? PalettePanel else { return }
        if !didRetreatForExternalDrag {
            if screenPoint.y > panel.expandedVisibleTopY + 12 {
                didRetreatForExternalDrag = true
                panel.setExternalDragRetreat(true)
            }
        } else {
            // Slide the shelf back up once the dragged card returns onto the Dock-aligned shelf strip.
            let shelfMinX = panel.frame.minX + Theme.Size.panelShadowPadHorizontal
            let shelfMaxX = panel.frame.maxX - Theme.Size.panelShadowPadHorizontal
            if screenPoint.y <= panel.retreatedVisibleTopY + 4,
                screenPoint.x >= shelfMinX, screenPoint.x <= shelfMaxX
            {
                didRetreatForExternalDrag = false
                panel.setExternalDragRetreat(false)
            }
        }
    }

    override func draggingSession(
        _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
    ) {
        let panel = window as? PalettePanel
        let drag = activeDrag
        let retreated = didRetreatForExternalDrag
        activeDrag = nil
        didRetreatForExternalDrag = false
        panel?.isDraggingCard = false

        let pointerScreen = NSEvent.mouseLocation
        let droppedInsideShelf = panel.map { p in
            let shelfMinX = p.frame.minX + Theme.Size.panelShadowPadHorizontal
            let shelfMaxX = p.frame.maxX - Theme.Size.panelShadowPadHorizontal
            return pointerScreen.y <= p.expandedVisibleTopY
                && pointerScreen.x >= shelfMinX && pointerScreen.x <= shelfMaxX
        } ?? false

        if operation != [], let drag, !drag.itemIDs.isEmpty, retreated || !droppedInsideShelf {
            onDraggingItemIDsChanged?([], false)
            onExternalDragCompleted?(drag.itemIDs)
            return
        }

        if retreated {
            panel?.setExternalDragRetreat(false)
        }

        guard let drag, let panel, let previewImage = drag.previewImage,
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else {
            onDraggingItemIDsChanged?([], true)
            return
        }

        let surfaceWindowRect = cardSurfaceWindowRectForID?(drag.primaryItemID)
            ?? drag.fallbackSurfaceWindowRect
        guard !surfaceWindowRect.isEmpty else {
            onDraggingItemIDsChanged?([], true)
            return
        }

        let expandedOrigin = panel.expandedFrame.origin
        let targetScreenRect = NSRect(
            x: expandedOrigin.x + surfaceWindowRect.minX,
            y: expandedOrigin.y + surfaceWindowRect.minY,
            width: surfaceWindowRect.width,
            height: surfaceWindowRect.height)
        let startScreenRect = NSRect(
            x: pointerScreen.x - drag.previewSize.width / 2,
            y: pointerScreen.y - drag.previewSize.height / 2,
            width: drag.previewSize.width,
            height: drag.previewSize.height)

        animateCancelledDragReturn(
            image: previewImage,
            from: startScreenRect,
            to: targetScreenRect,
            synchronizedWithRetreat: retreated)
    }

    private func cancelReturnAnimation(restoreSources: Bool) {
        returnAnimationGeneration &+= 1
        if let overlay = returnOverlayPanel {
            overlay.orderOut(nil)
            returnOverlayPanel = nil
        }
        if restoreSources {
            onDraggingItemIDsChanged?([], false)
        }
    }

    /// Flies the released 0.64× drag thumbnail straight into its exact 1.0× card slot on a GPU-backed
    /// Core Animation layer, then swaps instantaneously back to the real card with zero double-vision.
    private func animateCancelledDragReturn(
        image: NSImage,
        from startScreenRect: NSRect,
        to targetScreenRect: NSRect,
        synchronizedWithRetreat: Bool
    ) {
        cancelReturnAnimation(restoreSources: false)
        let generation = returnAnimationGeneration

        let pad: CGFloat = 36
        let canvasFrame = startScreenRect.union(targetScreenRect).insetBy(dx: -pad, dy: -pad).integral
        let overlay = NSPanel(
            contentRect: canvasFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.ignoresMouseEvents = true
        overlay.level = .popUpMenu
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        overlay.animationBehavior = .none

        let hostView = NSView(frame: NSRect(origin: .zero, size: canvasFrame.size))
        hostView.wantsLayer = true
        overlay.contentView = hostView

        let startLocal = NSRect(
            x: startScreenRect.minX - canvasFrame.minX,
            y: startScreenRect.minY - canvasFrame.minY,
            width: startScreenRect.width,
            height: startScreenRect.height)
        let endLocal = NSRect(
            x: targetScreenRect.minX - canvasFrame.minX,
            y: targetScreenRect.minY - canvasFrame.minY,
            width: targetScreenRect.width,
            height: targetScreenRect.height)

        let backingScale = overlay.backingScaleFactor
        let shadowLayer = CALayer()
        shadowLayer.contentsScale = backingScale
        shadowLayer.frame = startLocal
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = 0.26
        shadowLayer.shadowRadius = 10
        shadowLayer.shadowOffset = CGSize(width: 0, height: -4)

        let cardLayer = CALayer()
        cardLayer.contentsScale = backingScale
        cardLayer.frame = CGRect(origin: .zero, size: startLocal.size)
        cardLayer.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? image
        cardLayer.contentsGravity = .resize
        cardLayer.cornerRadius = Theme.Radius.card * 0.64
        cardLayer.cornerCurve = .continuous
        cardLayer.masksToBounds = true
        cardLayer.borderWidth = 1
        cardLayer.borderColor = NSColor.white.withAlphaComponent(0.32).cgColor
        shadowLayer.addSublayer(cardLayer)
        hostView.layer?.addSublayer(shadowLayer)

        returnOverlayPanel = overlay
        overlay.orderFrontRegardless()
        overlay.displayIfNeeded()

        let distance = hypot(targetScreenRect.midX - startScreenRect.midX,
                             targetScreenRect.midY - startScreenRect.midY)
        let duration: CFTimeInterval = synchronizedWithRetreat
            ? 0.25
            : min(0.26, max(0.18, 0.17 + Double(distance) * 0.00016))
        let timing = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)

        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(timing)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.returnAnimationGeneration == generation else { return }
                // Restore source card instantly underneath the pixel-aligned overlay before hiding it.
                self.onDraggingItemIDsChanged?([], false)
                self.returnOverlayPanel?.orderOut(nil)
                self.returnOverlayPanel = nil
            }
        }

        let startPos = CGPoint(x: startLocal.midX, y: startLocal.midY)
        let endPos = CGPoint(x: endLocal.midX, y: endLocal.midY)
        let startBounds = CGRect(origin: .zero, size: startLocal.size)
        let endBounds = CGRect(origin: .zero, size: endLocal.size)

        func animate(_ layer: CALayer, keyPath: String, from: Any, to: Any) {
            let anim = CABasicAnimation(keyPath: keyPath)
            anim.fromValue = from
            anim.toValue = to
            anim.duration = duration
            anim.timingFunction = timing
            layer.add(anim, forKey: keyPath)
        }

        shadowLayer.position = endPos
        shadowLayer.bounds = endBounds
        shadowLayer.shadowOpacity = 0.08
        shadowLayer.shadowRadius = 3
        shadowLayer.shadowOffset = CGSize(width: 0, height: -1)
        animate(shadowLayer, keyPath: "position", from: startPos, to: endPos)
        animate(shadowLayer, keyPath: "bounds", from: startBounds, to: endBounds)
        animate(shadowLayer, keyPath: "shadowOpacity", from: Float(0.26), to: Float(0.08))
        animate(shadowLayer, keyPath: "shadowRadius", from: CGFloat(10), to: CGFloat(3))
        animate(shadowLayer, keyPath: "shadowOffset", from: CGSize(width: 0, height: -4), to: CGSize(width: 0, height: -1))

        let endCardPos = CGPoint(x: endBounds.midX, y: endBounds.midY)
        let startCardPos = CGPoint(x: startBounds.midX, y: startBounds.midY)
        cardLayer.position = endCardPos
        cardLayer.bounds = endBounds
        cardLayer.cornerRadius = Theme.Radius.card
        cardLayer.borderColor = NSColor.clear.cgColor
        animate(cardLayer, keyPath: "position", from: startCardPos, to: endCardPos)
        animate(cardLayer, keyPath: "bounds", from: startBounds, to: endBounds)
        animate(cardLayer, keyPath: "cornerRadius", from: Theme.Radius.card * 0.64, to: Theme.Radius.card)
        animate(cardLayer, keyPath: "borderColor",
                from: NSColor.white.withAlphaComponent(0.32).cgColor,
                to: NSColor.clear.cgColor)

        CATransaction.commit()
    }

    private static func styledDragPreview(
        from source: NSImage?, size: NSSize, badgeCount: Int
    ) -> NSImage {
        let shadowPad: CGFloat = 12
        let canvas = NSSize(width: size.width + shadowPad * 2, height: size.height + shadowPad * 2)
        return NSImage(size: canvas, flipped: false) { _ in
            let cardRect = NSRect(x: shadowPad, y: shadowPad, width: size.width, height: size.height)
            let radius = Theme.Radius.card * 0.64
            let path = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)

            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.shadowBlurRadius = 10
            shadow.shadowOffset = NSSize(width: 0, height: -4)
            shadow.set()
            NSColor.white.withAlphaComponent(0.01).setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()

            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            if let source {
                source.draw(
                    in: cardRect,
                    from: NSRect(origin: .zero, size: source.size),
                    operation: .sourceOver,
                    fraction: 0.94)
            }
            NSGraphicsContext.restoreGraphicsState()

            NSColor.white.withAlphaComponent(0.32).setStroke()
            path.lineWidth = 1
            path.stroke()

            if badgeCount > 1 {
                let text = "\(badgeCount)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
                    .foregroundColor: NSColor.white,
                ]
                let textSize = text.size(withAttributes: attrs)
                let pillW = max(22, textSize.width + 12)
                let pillH: CGFloat = 22
                let pillRect = NSRect(
                    x: cardRect.maxX - pillW + 4,
                    y: cardRect.maxY - pillH + 4,
                    width: pillW,
                    height: pillH)
                let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: pillH / 2, yRadius: pillH / 2)
                NSColor.systemBlue.setFill()
                pillPath.fill()
                NSColor.white.withAlphaComponent(0.85).setStroke()
                pillPath.lineWidth = 1.5
                pillPath.stroke()
                text.draw(
                    at: NSPoint(
                        x: pillRect.midX - textSize.width / 2,
                        y: pillRect.midY - textSize.height / 2),
                    withAttributes: attrs)
            }
            return true
        }
    }
}
