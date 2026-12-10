import AppKit
import Observation
import SwiftUI

struct PasteTarget: Equatable {
    let name: String
    let iconPath: String?

    init?(app: NSRunningApplication?) {
        guard let app, !app.isTerminated else { return nil }
        guard let name = app.localizedName ?? app.executableURL?.lastPathComponent else { return nil }
        self.name = name
        if let bundleURL = app.bundleURL {
            iconPath = bundleURL.path
        } else if let bundleID = app.bundleIdentifier,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            iconPath = url.path
        } else if let execURL = app.executableURL {
            iconPath = execURL.path
        } else {
            iconPath = nil
        }
    }
}

enum StackNameEdit: Equatable {
    case create
    case rename(ClipboardStack.ID)
}

enum PaletteCommand: Equatable {
    case move(Int)
    case activate
    case pasteKeepingOpen
    case quickPaste(Int)
    case copy
    case delete
    case cancel
    case toggleActions
    case toggleQuickLook
    case focusSearch
    case pinToScreen
    case revealInFinder
    case toggleFavorite
    case cycleStack(Int)
    case selectStack(Int)
    case cycleType(Int)
    case clearQuery
    case settings
    case quit
}

extension ClipboardItem.Kind {
    var symbolName: String {
        switch self {
        case .text: "text.menu"
        case .markdown: "number"
        case .link: "link"
        case .path: "point.topleft.down.to.point.bottomright.curvepath"
        case .image: "photo"
        }
    }
}

enum ClipboardKindFilter: Equatable, CaseIterable {
    case all, text, markdown, link, path, image

    var title: LocalizedStringKey {
        LocalizedStringKey(kind?.typeLabel ?? "All Types")
    }

    var symbolName: String {
        kind?.symbolName ?? "list.bullet"
    }

    var kind: ClipboardItem.Kind? {
        switch self {
        case .all: nil
        case .text: .text
        case .markdown: .markdown
        case .link: .link
        case .path: .path
        case .image: .image
        }
    }
}

/// The shelf's single interaction state machine. AppKit keyboard events and SwiftUI mouse
/// actions both enter here, so commands do not depend on whichever embedded view is first responder.
@MainActor
@Observable
final class PaletteViewModel {
    private struct SearchRequest: Equatable {
        let query: String
        let kind: ClipboardKindFilter
        let stackID: ClipboardStack.ID?
    }

    enum StackTabTarget: Equatable, Hashable {
        case clipboard
        case stack(ClipboardStack.ID)
    }

    struct StackFlightRequest {
        let itemID: ClipboardItem.ID
        let startFrameInSurface: CGRect
        let targetFrameInSurface: CGRect
        let snapshot: NSImage
        let accentColor: NSColor
    }

    struct CardDeletePoofRequest {
        let startFrameInSurface: CGRect
        let snapshot: NSImage
    }

    struct PasteFlashEvent: Equatable {
        let itemID: ClipboardItem.ID
        let nonce: UInt64
    }

    private final class WeakViewBox {
        weak var view: NSView?
        init(_ view: NSView) { self.view = view }
    }

    var query = "" {
        didSet { queryChanged() }
    }
    var isSearchExpanded = false
    private(set) var kindFilter: ClipboardKindFilter = .all
    /// `nil` shows unstacked clipboard entries. A stack id shows only items in that stack.
    private(set) var stackFilter: ClipboardStack.ID? {
        didSet { core.clipboardStore.viewedStackID = stackFilter }
    }
    var stackNameEdit: StackNameEdit?
    var stackNameDraft = ""
    var stackCreateColor: ClipboardStackColor = .coral
    /// Anchor coordinates in window space (top-left flipped) for card-aligned menus and Quick Look.
    var selectedCardFrame: CGRect = .zero
    var quickLookOpen = false
    /// True while the user holds Command inside the shelf, revealing quick-paste `1`–`9` badges.
    var isCommandHeld = false
    /// Top-bar tab pill currently performing a spring receive-bounce after a card glides in.
    private(set) var bouncingTab: StackTabTarget?
    private(set) var bouncingNonce: UInt64 = 0
    /// Per-card green confirmation pulse triggered on Shift keep-open paste.
    private(set) var pasteFlashEvent: PasteFlashEvent?

    private(set) var results: [ClipboardItem] = []
    private(set) var resultsKindFilter: ClipboardKindFilter = .all
    private(set) var resultsStackFilter: ClipboardStack.ID?
    private(set) var resultsStackAdvances = true
    private(set) var resultsGeneration: UInt64 = 0
    private(set) var selectedID: ClipboardItem.ID? {
        didSet {
            if oldValue != selectedID {
                quickLookOpen = false
            }
            if preparedPreview?.itemID != selectedID { preparedPreview = nil }
        }
    }
    private(set) var preparedPreview: ClipboardPreviewPayload?
    private(set) var searchReady = true
    private(set) var scrollIntent = ScrollIntent(kind: .top)
    var pasteTarget: PasteTarget?

    @ObservationIgnored var onSearchFocusRequested: (() -> Void)?
    @ObservationIgnored var onSearchQueryChanged: (() -> Void)?
    @ObservationIgnored private var stackTabViewAnchors: [StackTabTarget: WeakViewBox] = [:]
    @ObservationIgnored var cardSnapshotProvider: ((ClipboardItem.ID) -> (image: NSImage, frameInSurface: CGRect)?)?
    @ObservationIgnored var onLaunchStackFlight: ((StackFlightRequest) -> Void)?
    @ObservationIgnored var onLaunchDeletePoof: ((CardDeletePoofRequest) -> Void)?

    @ObservationIgnored private unowned let core: AppCore
    private static let pageSize = 160
    @ObservationIgnored private var bounceClearTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var normalizedQuery = ""
    private var nextCursor: ClipboardSearchCursor?
    @ObservationIgnored private var loadedPageCount = 1
    @ObservationIgnored private var pendingStackTransitionAdvances = true
    @ObservationIgnored private var revisionObserver: ObservationToken?

    init(core: AppCore) {
        self.core = core
        revisionObserver = core.clipboardStore.observeRevision { [weak self] in
            guard let self,
                !self.core.clipboardStore.hasDeferredHistoryUpdates
            else { return }
            refreshResults(resetSelection: !searchReady, blockCommands: false)
        }
        refreshResults(resetSelection: true, blockCommands: true)
    }

    var isNamingStack: Bool { stackNameEdit != nil }
    var isClipboardPaused: Bool { core.isClipboardPaused }
    var hasMoreResults: Bool { nextCursor != nil }
    var canPaste: Bool { pasteTarget != nil && core.hasPasteTarget }

    var queryIsEmpty: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Accent color matching the currently rendered `results` (never jumps ahead of async search
    /// results when switching stacks, preventing a 1-frame header color flash on outgoing cards).
    var resultsStackColor: ClipboardStackColor? {
        guard let resultsStackFilter else { return nil }
        return core.clipboardStore.stacks.first { $0.id == resultsStackFilter }?.color
    }

    var selectionIndex: Int {
        guard let selectedID,
            let index = results.firstIndex(where: { $0.id == selectedID })
        else { return 0 }
        return index
    }

    var selectedItem: ClipboardItem? {
        guard let selectedID else { return nil }
        return results.first { $0.id == selectedID }
    }

    private var searchRequest: SearchRequest {
        SearchRequest(query: normalizedQuery, kind: kindFilter, stackID: stackFilter)
    }

    private func searchIsCurrent(_ request: SearchRequest) -> Bool {
        !Task.isCancelled && searchRequest == request
    }

    // MARK: - Stack Tab Anchors & Flights

    func registerStackTabView(_ view: NSView, for target: StackTabTarget) {
        stackTabViewAnchors[target] = WeakViewBox(view)
    }

    func stackTabFrameInSurface(for target: StackTabTarget) -> CGRect? {
        guard let view = stackTabViewAnchors[target]?.view,
            let panel = view.window as? PalettePanel,
            let surface = panel.glassSurfaceView,
            !view.isHiddenOrHasHiddenAncestor,
            view.bounds.width > 1, view.bounds.height > 1
        else { return nil }
        let rect = view.convert(view.bounds, to: surface)
        return CGRect(
            x: rect.minX,
            y: surface.bounds.height - rect.maxY,
            width: rect.width,
            height: rect.height)
    }

    /// Assigns an item to a Stack and plays the card-to-Stack glide flight + target pill bounce.
    func assignItem(_ item: ClipboardItem, to stackID: ClipboardStack.ID) {
        guard core.clipboardStore.stackID(for: item.id) != stackID else { return }
        let captured = cardSnapshotProvider?(item.id)
        let target: StackTabTarget = .stack(stackID)
        let targetRect = stackTabFrameInSurface(for: target)
        let accentColor = core.clipboardStore.stacks.first(where: { $0.id == stackID })?.color.nsColor
            ?? .systemBlue

        guard core.clipboardStore.assign(item.id, to: stackID) else { return }
        launchFlightIfPossible(
            itemID: item.id, captured: captured, to: target, targetRect: targetRect,
            accentColor: accentColor)
    }

    /// Removes an item from its current Stack and glides it smoothly back into the Clipboard tab.
    func removeItemFromStack(_ item: ClipboardItem) {
        guard core.clipboardStore.stackID(for: item.id) != nil else { return }
        let captured = cardSnapshotProvider?(item.id)
        let target: StackTabTarget = .clipboard
        let targetRect = stackTabFrameInSurface(for: target)

        guard core.clipboardStore.removeFromStack(item.id) else {
            NSSound.beep()
            return
        }
        launchFlightIfPossible(
            itemID: item.id, captured: captured, to: target, targetRect: targetRect,
            accentColor: .systemBlue)
    }

    private func launchFlightIfPossible(
        itemID: ClipboardItem.ID,
        captured: (image: NSImage, frameInSurface: CGRect)?,
        to target: StackTabTarget,
        targetRect: CGRect?,
        accentColor: NSColor
    ) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduceMotion, let captured, !captured.frameInSurface.isEmpty,
            let targetRect, !targetRect.isEmpty
        {
            onLaunchStackFlight?(
                StackFlightRequest(
                    itemID: itemID,
                    startFrameInSurface: captured.frameInSurface,
                    targetFrameInSurface: targetRect,
                    snapshot: captured.image,
                    accentColor: accentColor
                )
            )
            scheduleTabBounce(target, delay: .milliseconds(310))
        } else {
            scheduleTabBounce(target, delay: .zero)
        }
    }

    private func scheduleTabBounce(_ target: StackTabTarget, delay: Duration) {
        bounceClearTask?.cancel()
        bounceClearTask = Task { [weak self] in
            if delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            guard let self else { return }
            self.bouncingTab = target
            self.bouncingNonce &+= 1
            do { try await Task.sleep(for: .milliseconds(260)) } catch { return }
            if self.bouncingTab == target {
                self.bouncingTab = nil
            }
        }
    }

    // MARK: - Preview & Transfer Feedback

    /// Accept only the current selection and source version, including asynchronous completions.
    func acceptPreview(_ payload: ClipboardPreviewPayload) {
        guard let item = selectedItem, payload.matches(item) else { return }
        if preparedPreview !== payload { preparedPreview = payload }
    }

    private func currentPreview(for item: ClipboardItem) -> ClipboardPreviewPayload? {
        if let preparedPreview, preparedPreview.matches(item) { return preparedPreview }
        return ClipboardPreviewPayload.cached(for: item)
    }

    func canCopy(_ item: ClipboardItem) -> Bool {
        if item.hasImagePreview,
            currentPreview(for: item)?.details.contentState == .notFound
        { return false }
        return true
    }

    func recordKeepOpenPasteSuccess(itemID: ClipboardItem.ID) {
        pasteFlashEvent = PasteFlashEvent(
            itemID: itemID,
            nonce: (pasteFlashEvent?.nonce ?? 0) &+ 1)
    }

    func recordExternalDragSuccess(for itemID: ClipboardItem.ID) {
        core.clipboardStore.recordHistoryAction(id: itemID, deferPublication: false)
    }

    func dismissShelfAfterExternalDrag() {
        core.hidePalette(restoreFocus: false)
    }

    // MARK: - Presentation Lifecycle

    /// Reset while hidden so clearing a previous search does not delay the next shortcut.
    func prepareForNextPresentation() {
        preparedPreview = nil
        resetPresentationState()
        scrollIntent = ScrollIntent(kind: .top)
        if searchReady { selectedID = results.first?.id }
    }

    private func resetPresentationState() {
        cancelStackName()
        quickLookOpen = false
        isSearchExpanded = false
        isCommandHeld = false
        bouncingTab = nil
        pasteFlashEvent = nil
        bounceClearTask?.cancel()
        bounceClearTask = nil
        if !query.isEmpty { query = "" }
    }

    private func selectFirstResult() {
        let firstID = results.first?.id
        if selectedID != firstID { selectedID = firstID }
        let payload = results.first.flatMap { ClipboardPreviewPayload.cached(for: $0) }
        if preparedPreview !== payload { preparedPreview = payload }
    }

    func prepare() async {
        resetPresentationState()

        // A revision can replace either the search or the first item while its image loads.
        // Hold the prepared payload strongly until SwiftUI has consumed the first frame.
        while !Task.isCancelled {
            while let task = searchTask {
                await task.value
                guard !Task.isCancelled else { return }
            }
            selectFirstResult()
            guard let item = selectedItem else {
                preparedPreview = nil
                return
            }
            let payload = await ClipboardPreviewPayload.load(
                for: item, imageURL: core.clipboardStore.imageURL(for: item), store: core.clipboardStore)
            guard !Task.isCancelled else { return }
            guard searchTask == nil, results.first?.id == item.id else { continue }
            if preparedPreview !== payload { preparedPreview = payload }
            return
        }
    }

    // MARK: - Selection, Menus & Inline Controls

    func select(_ id: ClipboardItem.ID, follow: Bool = false) {
        selectedID = id
        if follow { scrollIntent = ScrollIntent(kind: .follow) }
    }

    func openActions(for id: ClipboardItem.ID, anchor: CGPoint? = nil) {
        guard searchReady, let item = item(withID: id) else { return }
        select(id)
        quickLookOpen = false
        PaletteNativeMenu.present(.cardActions(item, anchor: anchor), core: core, vm: self)
    }

    func toggleAppMenu(anchor: CGPoint? = nil) {
        quickLookOpen = false
        PaletteNativeMenu.present(.appMenu(anchor: anchor), core: core, vm: self)
    }

    func toggleTypeFilter(anchor: CGPoint? = nil) {
        quickLookOpen = false
        PaletteNativeMenu.present(.typeFilter(anchor: anchor), core: core, vm: self)
    }

    func openStackActions(_ stack: ClipboardStack, anchor: CGPoint? = nil) {
        guard !stack.isFavorites else { return }
        quickLookOpen = false
        PaletteNativeMenu.present(.stackActions(stack, anchor: anchor), core: core, vm: self)
    }

    func selectKindFilter(_ filter: ClipboardKindFilter) {
        applyKindFilter(filter)
    }

    func selectStackTab(_ stackID: ClipboardStack.ID?) {
        cancelStackName()
        let stacks = core.clipboardStore.stacks
        let current = currentStackIndex(in: stacks)
        let target = stackID.flatMap { id in
            stacks.firstIndex(where: { $0.id == id }).map { $0 + 1 }
        } ?? 0
        pendingStackTransitionAdvances = target >= current
        applyStackFilter(stackID)
    }

    func expandSearch() {
        cancelStackName()
        quickLookOpen = false
        isSearchExpanded = true
        onSearchFocusRequested?()
    }

    func beginInlineStackCreate() {
        quickLookOpen = false
        stackNameDraft = ""
        stackCreateColor = core.clipboardStore.nextStackColor()
        stackNameEdit = .create
    }

    func openStackCreateColorPicker(anchor: CGPoint) {
        PaletteNativeMenu.present(
            .stackColorPicker(current: stackCreateColor, anchor: anchor) { [weak self] color in
                self?.stackCreateColor = color
            },
            core: core,
            vm: self
        )
    }

    func beginRename(_ stack: ClipboardStack) {
        stackNameDraft = stack.name
        stackNameEdit = .rename(stack.id)
    }

    func cancelStackName() {
        guard stackNameEdit != nil else { return }
        stackNameEdit = nil
        stackNameDraft = ""
    }

    func commitStackName() {
        guard let edit = stackNameEdit else { return }
        let name = stackNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            cancelStackName()
            return
        }
        switch edit {
        case .create:
            guard let stack = core.clipboardStore.createStack(name: name, color: stackCreateColor) else { return }
            cancelStackName()
            applyStackFilter(stack.id)
        case .rename(let id):
            guard core.clipboardStore.renameStack(id, to: name) else { return }
            cancelStackName()
        }
    }

    func deleteEntry(_ item: ClipboardItem) {
        let removedIndex = selectionIndex
        let captured = cardSnapshotProvider?(item.id)
        guard core.clipboardStore.remove(item) else {
            NSSound.beep()
            return
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            let captured, !captured.frameInSurface.isEmpty
        {
            onLaunchDeletePoof?(
                CardDeletePoofRequest(
                    startFrameInSurface: captured.frameInSurface,
                    snapshot: captured.image
                )
            )
        }
        results.removeAll { $0.id == item.id }
        resultsGeneration &+= 1
        if results.isEmpty {
            selectedID = nil
        } else {
            selectedID = results[min(removedIndex, results.count - 1)].id
        }
    }

    func confirmDeleteStack(_ stack: ClipboardStack) {
        let locale = core.settings.language.locale
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(
            format: AppLocalization.string("Delete Stack %@?", locale: locale),
            locale: locale,
            stack.name
        )
        alert.informativeText = AppLocalization.string(
            "Items in this stack will also be deleted. This can't be undone.", locale: locale)
        alert.addButton(withTitle: AppLocalization.string("Delete", locale: locale))
        alert.addButton(withTitle: AppLocalization.string("Cancel", locale: locale))
        alert.buttons.first?.hasDestructiveAction = true
        guard core.runModalAlert(alert) == .alertFirstButtonReturn else { return }
        guard core.clipboardStore.deleteStack(stack.id) else { return }
        if stackFilter == stack.id {
            applyStackFilter(nil)
        }
    }

    func toggleQuickLook() {
        guard searchReady, !isNamingStack, selectedItem != nil else { return }
        quickLookOpen.toggle()
    }

    // MARK: - Command Routing

    @discardableResult
    func handle(_ command: PaletteCommand) -> Bool {
        switch command {
        case .move(let delta):
            moveSelection(delta)
        case .activate:
            if searchReady, canPaste, let item = selectedItem, canCopy(item) {
                core.paste(item)
            }
        case .pasteKeepingOpen:
            guard searchReady, canPaste, !isNamingStack, let item = selectedItem, canCopy(item) else {
                return true
            }
            core.pasteKeepingWindowOpen(item)
        case .quickPaste(let index):
            guard searchReady, !isNamingStack, results.indices.contains(index) else { return true }
            let item = results[index]
            select(item.id, follow: true)
            if canPaste, canCopy(item) {
                core.paste(item)
            } else if canCopy(item) {
                core.copyToClipboard(item)
            }
        case .copy:
            guard searchReady, let item = selectedItem, canCopy(item) else { return true }
            core.copyToClipboard(item)
        case .delete:
            guard searchReady, !isNamingStack, let item = selectedItem else { return true }
            deleteEntry(item)
        case .cancel:
            if quickLookOpen {
                quickLookOpen = false
            } else if !queryIsEmpty {
                query = ""
                isSearchExpanded = false
            } else if isSearchExpanded {
                isSearchExpanded = false
            } else {
                core.hidePalette()
            }
        case .toggleActions:
            guard searchReady, let item = selectedItem else { return true }
            let anchor = selectedCardFrame.isEmpty
                ? nil
                : CGPoint(x: selectedCardFrame.midX, y: selectedCardFrame.minY + 24)
            openActions(for: item.id, anchor: anchor)
        case .toggleQuickLook:
            toggleQuickLook()
        case .focusSearch:
            expandSearch()
        case .pinToScreen:
            guard searchReady, let item = selectedItem, item.canPinToScreen else { return true }
            core.pinToScreen(item)
        case .revealInFinder:
            guard searchReady, let item = selectedItem,
                item.hasImagePreview || item.kind == .path else { return true }
            core.revealClipboardItem(item)
        case .toggleFavorite:
            guard searchReady, let item = selectedItem else { return true }
            let currentStack = core.clipboardStore.stackID(for: item.id)
            if currentStack == ClipboardStack.favoritesID {
                removeItemFromStack(item)
            } else {
                assignItem(item, to: ClipboardStack.favoritesID)
            }
        case .cycleStack(let delta):
            guard !isNamingStack else { return true }
            cycleStack(by: delta)
        case .selectStack(let index):
            guard !isNamingStack else { return true }
            selectStack(at: index)
        case .cycleType(let delta):
            cycleType(by: delta)
        case .clearQuery:
            if !queryIsEmpty { query = "" }
        case .settings:
            core.showSettings()
        case .quit:
            core.requestQuit()
        }
        return true
    }

    // MARK: - Filtering & Async Pagination

    private func item(withID id: ClipboardItem.ID) -> ClipboardItem? {
        core.clipboardStore.items.first { $0.id == id }
            ?? results.first { $0.id == id }
    }

    private func moveSelection(_ delta: Int) {
        guard searchReady, !results.isEmpty else { return }
        let next: Int
        if let selectedID, let current = results.firstIndex(where: { $0.id == selectedID }) {
            next = min(max(current + delta, 0), results.count - 1)
        } else {
            next = delta < 0 ? results.count - 1 : 0
        }
        selectedID = results[next].id
        scrollIntent = ScrollIntent(kind: .follow)
    }

    private func currentStackIndex(in stacks: [ClipboardStack]) -> Int {
        stackFilter.flatMap { id in
            stacks.firstIndex(where: { $0.id == id }).map { $0 + 1 }
        } ?? 0
    }

    /// Clipboard is index 0, followed by stacks in display order.
    private func selectStack(at index: Int) {
        let stacks = core.clipboardStore.stacks
        guard index >= 0, index <= stacks.count else { return }
        let targetID: ClipboardStack.ID? = index == 0 ? nil : stacks[index - 1].id
        if targetID != stackFilter {
            pendingStackTransitionAdvances = index >= currentStackIndex(in: stacks)
            applyStackFilter(targetID)
        }
    }

    /// Clipboard is the first stop, then stacks in display order. The list wraps.
    private func cycleStack(by delta: Int) {
        let stacks = core.clipboardStore.stacks
        let count = stacks.count + 1
        guard count > 1, delta != 0 else { return }
        let current = currentStackIndex(in: stacks)
        let next = ((current + delta) % count + count) % count
        guard next != current else { return }
        pendingStackTransitionAdvances = delta > 0
        applyStackFilter(next == 0 ? nil : stacks[next - 1].id)
    }

    /// All Types is the first stop, then each kind in order. The list wraps.
    private func cycleType(by delta: Int) {
        let destinations = ClipboardKindFilter.allCases
        guard destinations.count > 1, delta != 0 else { return }
        let current = destinations.firstIndex(of: kindFilter) ?? 0
        let count = destinations.count
        let next = ((current + delta) % count + count) % count
        guard next != current else { return }
        applyKindFilter(destinations[next])
    }

    private func applyStackFilter(_ stackID: ClipboardStack.ID?) {
        guard stackFilter != stackID else { return }
        stackFilter = stackID
        searchCriteriaChanged()
    }

    private func applyKindFilter(_ filter: ClipboardKindFilter) {
        guard kindFilter != filter else { return }
        kindFilter = filter
        searchCriteriaChanged()
    }

    private func queryChanged() {
        normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        onSearchQueryChanged?()
        searchCriteriaChanged()
    }

    private func searchCriteriaChanged() {
        quickLookOpen = false
        scrollIntent = ScrollIntent(kind: .top)
        refreshResults(resetSelection: true, blockCommands: true)
    }

    private func refreshResults(resetSelection: Bool, blockCommands: Bool) {
        searchTask?.cancel()
        nextCursor = nil
        if resetSelection { loadedPageCount = 1 }
        if blockCommands { searchReady = false }

        let request = searchRequest
        let pageLimit = Self.pageSize * loadedPageCount
        let startingPageCount = loadedPageCount
        searchTask = Task { [weak self] in
            guard let self else { return }
            let page = await core.clipboardStore.searchAsync(
                request.query, kind: request.kind.kind, stackID: request.stackID,
                after: nil, limit: pageLimit)
            if page.failed {
                self.keepCurrentResultsAfterFailedSearch(request)
                return
            }
            guard self.searchIsCurrent(request) else { return }
            nextCursor = page.nextCursor
            loadedPageCount = startingPageCount
            applyResults(page.items, resetSelection: resetSelection)
            searchTask = nil
        }
    }

    func loadMoreResults() {
        guard searchReady, let initialCursor = nextCursor, searchTask == nil else { return }
        let request = searchRequest
        searchTask = Task { [weak self] in
            guard let self else { return }
            var cursor = initialCursor
            var seen = Set(results.map(\.id))
            while true {
                let page = await core.clipboardStore.searchAsync(
                    request.query, kind: request.kind.kind, stackID: request.stackID,
                    after: cursor, limit: Self.pageSize)
                guard self.searchIsCurrent(request), self.nextCursor == cursor else { return }
                if page.failed { break }
                nextCursor = page.nextCursor
                loadedPageCount += 1
                let additions = page.items.filter { seen.insert($0.id).inserted }
                if !additions.isEmpty {
                    results.append(contentsOf: additions)
                    resultsGeneration &+= 1
                    break
                }
                guard let next = page.nextCursor else { break }
                cursor = next
            }
            searchTask = nil
        }
    }

    /// A database error is not an empty history. Leave the visible page in place when this search is still current.
    private func keepCurrentResultsAfterFailedSearch(_ request: SearchRequest) {
        guard searchIsCurrent(request) else { return }
        searchReady = true
        searchTask = nil
    }

    private func applyResults(
        _ newResults: [ClipboardItem], resetSelection: Bool
    ) {
        // Preserve the user's current selection, including navigation performed while the
        // background query was running, rather than restoring its request-time snapshot.
        let priorID = selectedID
        let priorIndex = selectionIndex
        resultsKindFilter = kindFilter
        resultsStackFilter = stackFilter
        resultsStackAdvances = pendingStackTransitionAdvances
        results = newResults
        resultsGeneration &+= 1
        searchReady = true

        guard !newResults.isEmpty else {
            selectedID = nil
            return
        }
        if resetSelection {
            selectedID = newResults[0].id
        } else if let priorID, newResults.contains(where: { $0.id == priorID }) {
            selectedID = priorID
        } else if priorID == nil {
            selectedID = nil
        } else {
            let index = min(priorIndex, newResults.count - 1)
            selectedID = newResults[index].id
        }
    }
}
