import AppKit
import Carbon.HIToolbox
import QuartzCore
import SwiftUI

@MainActor
protocol PaletteHoverHandling: AnyObject {
    func clearHover()
    func mouseMoved(with event: NSEvent)
}

/// The sole keyboard gateway for the palette window. It receives key events before the current
/// first responder, so embedded AppKit views and SwiftUI focus changes cannot disable commands.
final class PalettePanel: NSPanel {
    weak var paletteViewModel: PaletteViewModel? {
        didSet {
            paletteViewModel?.onSearchFocusRequested = { [weak self] in
                self?.requestSearchFocus()
            }
            paletteViewModel?.onSearchQueryChanged = { [weak self] in
                self?.beginKeyboardSelection()
            }
            paletteViewModel?.onLaunchStackFlight = { [weak self] request in
                self?.flightOverlay?.launch(request)
            }
            paletteViewModel?.onLaunchDeletePoof = { [weak self] request in
                self?.flightOverlay?.launchDeletePoof(request)
            }
        }
    }

    private let mouseLocation: () -> NSPoint
    private var hoverActivationMouseLocation: NSPoint
    private var pointerHasMoved = false
    private weak var hoverHandler: (any PaletteHoverHandling)?

    var hoverMouseLocation: NSPoint { mouseLocation() }

    func beginPresentation() {
        beginKeyboardSelection()
        paletteViewModel?.isCommandHeld = NSEvent.modifierFlags.contains(.command)
    }

    func registerHoverHandler(_ handler: any PaletteHoverHandling) {
        hoverHandler = handler
    }

    /// Keyboard input owns selection until the physical pointer moves again. Keep this
    /// in the panel so asynchronous results and an empty list cannot reset ownership.
    func beginKeyboardSelection() {
        hoverActivationMouseLocation = hoverMouseLocation
        pointerHasMoved = false
        hoverHandler?.clearHover()
    }

    /// A stationary pointer cannot override a presentation or keyboard selection.
    var allowsHoverSelection: Bool {
        guard isVisible else { return false }
        if !pointerHasMoved {
            let location = hoverMouseLocation
            pointerHasMoved = hypot(
                location.x - hoverActivationMouseLocation.x,
                location.y - hoverActivationMouseLocation.y) >= 1
        }
        return pointerHasMoved
    }

    private weak var searchField: NSTextField?
    private weak var searchPillView: NSView?
    private weak var typeFilterPillView: NSView?
    private weak var stackNamePillView: NSView?
    private weak var glassView: NSGlassEffectView?
    private weak var flightOverlay: StackFlightOverlayView?
    private var pendingSearchFocusRequest: UUID?
    private var isRetreatedForExternalDrag = false
    private var externalDragRestFrame: NSRect?
    private var externalDragRetreatGeneration: UInt64 = 0
    private let searchInputSourceGuard = SearchInputSourceGuard()
    weak var settings: AppSettings?
    var isDraggingCard = false

    /// The visible Liquid Glass surface (excluding transparent outer shadow padding).
    var glassSurfaceView: NSView? { glassView }

    /// The shelf frame when fully expanded (even while temporarily retreated to the Dock edge).
    var expandedFrame: NSRect {
        externalDragRestFrame ?? frame
    }

    /// Visible top Y of the Liquid Glass shelf when fully expanded.
    var expandedVisibleTopY: CGFloat {
        expandedFrame.maxY - Theme.Size.panelShadowPadTop
    }

    /// Visible top Y of the Liquid Glass shelf when retreated for external drag: aligns flush
    /// with the top of a bottom-docked Dock (`visibleFrame.minY`), or leaves a 56pt peek strip
    /// if the Dock is auto-hidden or on a side edge.
    var retreatedVisibleTopY: CGFloat {
        let base = externalDragRestFrame ?? frame
        let targetScreen = screen
            ?? NSScreen.screens.first { $0.frame.intersects(base) }
            ?? NSScreen.main
        guard let targetScreen else { return base.minY + 56 }
        let dockHeight = max(0, targetScreen.visibleFrame.minY - targetScreen.frame.minY)
        return targetScreen.frame.minY + (dockHeight > 8 ? dockHeight : 56)
    }

    private var retreatedFrame: NSRect {
        let base = externalDragRestFrame ?? frame
        let targetMaxY = retreatedVisibleTopY + Theme.Size.panelShadowPadTop
        let targetOriginY = min(base.minY, (targetMaxY - base.height).rounded())
        return NSRect(x: base.minX, y: targetOriginY, width: base.width, height: base.height)
    }

    func cancelExternalDragRetreat() {
        externalDragRetreatGeneration &+= 1
        isRetreatedForExternalDrag = false
        externalDragRestFrame = nil
    }

    func setExternalDragRetreat(_ retreated: Bool) {
        guard isRetreatedForExternalDrag != retreated else { return }
        isRetreatedForExternalDrag = retreated
        externalDragRetreatGeneration &+= 1
        let generation = externalDragRetreatGeneration

        if retreated {
            if externalDragRestFrame == nil {
                externalDragRestFrame = frame
            }
            ignoresMouseEvents = true
        } else {
            ignoresMouseEvents = false
        }

        let targetFrame = retreated ? retreatedFrame : (externalDragRestFrame ?? frame)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            setFrame(targetFrame, display: true)
            if !retreated { externalDragRestFrame = nil }
            return
        }

        // Match the shelf's open/close vertical slide cadence with no alpha fade.
        let timing = retreated
            ? CAMediaTimingFunction(controlPoints: 0.42, 0, 0.2, 1)
            : CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24
            ctx.timingFunction = timing
            self.animator().setFrame(targetFrame, display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.externalDragRetreatGeneration == generation, self.isVisible else { return }
                if self.frame != targetFrame {
                    self.setFrame(targetFrame, display: true)
                }
                if !retreated {
                    self.externalDragRestFrame = nil
                }
            }
        })
    }

    func registerSearchPillView(_ view: NSView) { searchPillView = view }
    func registerTypeFilterPillView(_ view: NSView) { typeFilterPillView = view }
    func registerStackNamePillView(_ view: NSView) { stackNamePillView = view }

    private static let relevantModifiers: NSEvent.ModifierFlags = [
        .command, .option, .control, .shift,
    ]

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown { beginKeyboardSelection() }
        // Palette commands (including deletion undo) take priority over the application's Edit menu.
        if event.type == .keyDown, route(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged {
            let held = event.modifierFlags.contains(.command)
            if paletteViewModel?.isCommandHeld != held {
                paletteViewModel?.isCommandHeld = held
            }
        }
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            if let vm = paletteViewModel, vm.quickLookOpen {
                vm.quickLookOpen = false
                return
            }
        }
        if event.type == .leftMouseDown {
            handleOutsideInlineControlClick(event)
        }
        if event.type == .keyDown { beginKeyboardSelection() }
        if event.type == .keyDown, route(event) { return }
        if event.type == .keyDown { _ = moveSearchFocusForTyping(event) }
        super.sendEvent(event)
        // Keep movement delivery independent of tracking-area invalidation during list
        // updates and content reattachment. The collection view still owns hit testing and hover feedback.
        if event.type == .mouseMoved {
            hoverHandler?.mouseMoved(with: event)
        }
    }

    private var isSearchFieldFocused: Bool {
        guard let editor = searchField?.currentEditor() else { return false }
        return firstResponder === editor
    }

    private func resignSearchFocus() {
        pendingSearchFocusRequest = nil
        if isSearchFieldFocused {
            makeFirstResponder(nil)
        }
        searchInputSourceGuard.restore()
    }

    func searchFieldDidBecomeFirstResponder(_ field: NSTextField) {
        let enforceEnglish = settings?.useEnglishInputInSearch == true
        if let editor = field.currentEditor() {
            editor.inputContext?.allowedInputSourceLocales = enforceEnglish
                ? [NSAllRomanInputSourcesLocaleIdentifier]
                : nil
        }
        if enforceEnglish {
            searchInputSourceGuard.activate()
        }
    }

    func searchFieldDidEndEditing(_ field: NSTextField) {
        field.currentEditor()?.inputContext?.allowedInputSourceLocales = nil
        searchInputSourceGuard.restore()
    }

    @discardableResult
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let wasSearchFocused = isSearchFieldFocused
        let result = super.makeFirstResponder(responder)
        if wasSearchFocused && !isSearchFieldFocused {
            searchField?.currentEditor()?.inputContext?.allowedInputSourceLocales = nil
            searchInputSourceGuard.restore()
        }
        return result
    }

    private func handleOutsideInlineControlClick(_ event: NSEvent) {
        guard let vm = paletteViewModel else { return }
        let point = event.locationInWindow
        if vm.isSearchExpanded {
            let inSearch = viewContainsWindowPoint(searchPillView, point)
            let inFilter = viewContainsWindowPoint(typeFilterPillView, point)
            if !inSearch && !inFilter {
                // Always hand focus back to the card strip when clicking outside the search pill,
                // keeping the active search query & filtered results intact.
                resignSearchFocus()
                if vm.queryIsEmpty {
                    vm.isSearchExpanded = false
                }
            }
        }
        if vm.isNamingStack, !viewContainsWindowPoint(stackNamePillView, point) {
            vm.cancelStackName()
            makeFirstResponder(nil)
        }
    }

    private func viewContainsWindowPoint(_ view: NSView?, _ windowPoint: NSPoint) -> Bool {
        guard let view, view.window === self, !view.isHiddenOrHasHiddenAncestor else { return false }
        let local = view.convert(windowPoint, from: nil)
        return view.bounds.insetBy(dx: -4, dy: -4).contains(local)
    }

    /// Allow the shelf to sit over the Dock and slide smoothly from below the screen edge.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func orderOut(_ sender: Any?) {
        paletteViewModel?.isCommandHeld = false
        isDraggingCard = false
        cancelExternalDragRetreat()
        searchField?.currentEditor()?.inputContext?.allowedInputSourceLocales = nil
        searchInputSourceGuard.restore()
        flightOverlay?.clearActiveFlights()
        super.orderOut(sender)
    }

    private func route(_ event: NSEvent) -> Bool {
        guard let paletteViewModel else { return false }
        // Candidate selection and composition keys belong to the active input method.
        if let editor = firstResponder as? NSTextView, editor.hasMarkedText() {
            return false
        }
        let keyCode = Int(event.keyCode)
        let modifiers = event.modifierFlags.intersection(Self.relevantModifiers)
        if let handled = routeStackNaming(
            keyCode: keyCode, modifiers: modifiers, viewModel: paletteViewModel)
        {
            return handled
        }
        let shortcut = AppShortcut(event: event)

        if modifiers == .shift, keyCode == kVK_LeftArrow {
            return paletteViewModel.handle(.extendSelection(-1))
        }
        if modifiers == .shift, keyCode == kVK_RightArrow {
            return paletteViewModel.handle(.extendSelection(1))
        }
        if modifiers == .shift, keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter {
            return handleOnce(.pasteKeepingOpen, event: event)
        }

        if modifiers == .command, keyCode == kVK_ANSI_Z {
            if event.isARepeat { return true }
            if let editor = firstResponder as? NSTextView, editor.hasMarkedText() {
                return false
            }
            _ = undoTextEdit()
            return true
        }

        if modifiers == .command {
            if let cardIndex = Self.stackIndex(forNumberKeyCode: keyCode) {
                return handleOnce(.quickPaste(cardIndex), event: event)
            }
            switch keyCode {
            case kVK_ANSI_Comma:
                return handleOnce(.settings, event: event)
            case kVK_ANSI_Q:
                return handleOnce(.quit, event: event)
            case kVK_Delete:
                return paletteViewModel.handle(.clearQuery)
            default:
                break
            }
        }

        if modifiers == .command, keyCode == kVK_ANSI_C,
            canCopySelectedText(viewModel: paletteViewModel),
            copySelectedText()
        {
            return true
        }

        // User-customizable palette & action shortcuts (single source of truth).
        // Yield bare editing keys (Backspace / Delete) only while the search field actively holds
        // focus. Bare Space never enters the search box (IME composition already exited above),
        // matching Paste so pressing Space during search always triggers Quick Look cleanly.
        func matchesShortcut(_ action: KitShortcut) -> Bool {
            guard action.matches(shortcut) else { return false }
            if isSearchFieldFocused, let shortcut, shortcut.isTextEditingSingleKey {
                if action == .quickLook, shortcut.keyCode == kVK_Space, shortcut.modifiers == 0 {
                    return true
                }
                return false
            }
            return true
        }

        if matchesShortcut(.focusSearch) {
            return handleOnce(.focusSearch, event: event)
        }
        if matchesShortcut(.previousStack) {
            return paletteViewModel.handle(.cycleStack(-1))
        }
        if matchesShortcut(.nextStack) {
            return paletteViewModel.handle(.cycleStack(1))
        }
        if matchesShortcut(.actions) {
            return handleOnce(.toggleActions, event: event)
        }
        if matchesShortcut(.quickLook) {
            if isSearchFieldFocused { resignSearchFocus() }
            return handleOnce(.toggleQuickLook, event: event)
        }
        if matchesShortcut(.copyToClipboard) {
            return handleOnce(.copy, event: event)
        }
        if matchesShortcut(.pinToScreen) {
            return handleOnce(.pinToScreen, event: event)
        }
        if matchesShortcut(.toggleFavorite) {
            return handleOnce(.toggleFavorite, event: event)
        }
        if matchesShortcut(.deleteEntry) {
            return handleOnce(.delete, event: event)
        }

        if modifiers == .command {
            switch keyCode {
            case kVK_ANSI_C, kVK_ANSI_X, kVK_ANSI_V, kVK_ANSI_A:
                if handleEditingShortcut(keyCode) { return true }
            default:
                break
            }
        }

        if modifiers.isEmpty {
            switch keyCode {
            case kVK_DownArrow:
                if isSearchFieldFocused {
                    resignSearchFocus()
                    return true
                }
                return paletteViewModel.handle(.move(1))
            case kVK_UpArrow:
                if isSearchFieldFocused {
                    resignSearchFocus()
                    return true
                }
                return paletteViewModel.handle(.move(-1))
            case kVK_LeftArrow:
                guard canNavigateCardsHorizontally(viewModel: paletteViewModel) else { break }
                return paletteViewModel.handle(.move(-1))
            case kVK_RightArrow:
                guard canNavigateCardsHorizontally(viewModel: paletteViewModel) else { break }
                return paletteViewModel.handle(.move(1))
            case kVK_Space where isSearchFieldFocused:
                // Ignore bare Space in the search box (IME composition already returned above).
                return true
            case kVK_Return, kVK_ANSI_KeypadEnter:
                return handleOnce(.activate, event: event)
            case kVK_Escape:
                return paletteViewModel.handle(.cancel)
            default:
                break
            }
        }

        return false
    }

    /// `true` consumes the key, `false` lets the stack name field see it, `nil` is not naming.
    private func routeStackNaming(
        keyCode: Int, modifiers: NSEvent.ModifierFlags, viewModel: PaletteViewModel
    ) -> Bool? {
        guard viewModel.isNamingStack else { return nil }
        if modifiers.isEmpty {
            switch keyCode {
            case kVK_Escape:
                viewModel.cancelStackName()
                return true
            case kVK_Return, kVK_ANSI_KeypadEnter:
                viewModel.commitStackName()
                return true
            case kVK_UpArrow, kVK_DownArrow, kVK_Tab:
                return true
            default:
                return false
            }
        }
        if modifiers == .shift, keyCode == kVK_Tab {
            return true
        }
        if modifiers == .command {
            if Self.stackIndex(forNumberKeyCode: keyCode) != nil {
                return true
            }
            switch keyCode {
            case kVK_ANSI_Z:
                _ = undoTextEdit()
                return true
            case kVK_ANSI_C, kVK_ANSI_X, kVK_ANSI_V, kVK_ANSI_A:
                return handleEditingShortcut(keyCode)
            default:
                return nil
            }
        }
        return false
    }

    private func handleOnce(_ command: PaletteCommand, event: NSEvent) -> Bool {
        if event.isARepeat { return true }
        return paletteViewModel?.handle(command) ?? false
    }

    private func canNavigateCardsHorizontally(viewModel: PaletteViewModel) -> Bool {
        if firstResponder is PreviewTextView { return false }
        // Let left/right move the search caret only while actively editing a non-empty query.
        if isSearchFieldFocused, !viewModel.query.isEmpty {
            return false
        }
        return true
    }

    private static func stackIndex(forNumberKeyCode keyCode: Int) -> Int? {
        switch keyCode {
        case kVK_ANSI_1: 0
        case kVK_ANSI_2: 1
        case kVK_ANSI_3: 2
        case kVK_ANSI_4: 3
        case kVK_ANSI_5: 4
        case kVK_ANSI_6: 5
        case kVK_ANSI_7: 6
        case kVK_ANSI_8: 7
        case kVK_ANSI_9: 8
        default: nil
        }
    }

    func registerSearchField(_ field: NSTextField) {
        searchField = field
        schedulePendingSearchFocus()
    }

    func requestSearchFocus() {
        let request = UUID()
        pendingSearchFocusRequest = request
        if !focusSearch(for: request) { scheduleSearchFocus(for: request) }
    }

    private func schedulePendingSearchFocus() {
        guard let request = pendingSearchFocusRequest else { return }
        scheduleSearchFocus(for: request)
    }

    private func scheduleSearchFocus(for request: UUID) {
        DispatchQueue.main.async { [weak self] in
            _ = self?.focusSearch(for: request)
        }
    }

    @discardableResult
    private func focusSearch(for request: UUID) -> Bool {
        guard paletteViewModel?.isNamingStack != true else {
            pendingSearchFocusRequest = nil
            return false
        }
        guard pendingSearchFocusRequest == request, isVisible, isKeyWindow,
            let searchField, searchField.isEnabled
        else { return false }
        guard makeFirstResponder(searchField) else { return false }
        pendingSearchFocusRequest = nil
        return true
    }

    private func undoTextEdit() -> Bool {
        guard let editor = firstResponder as? NSTextView, editor.isEditable,
            !editor.hasMarkedText(), let manager = editor.undoManager, manager.canUndo
        else { return false }
        manager.undo()
        return true
    }

    /// Keep palette editing clean and identify copied text as Kit content.
    private func handleEditingShortcut(_ keyCode: Int) -> Bool {
        guard let editor = firstResponder as? NSTextView else { return false }

        switch keyCode {
        case kVK_ANSI_C:
            return copySelectedText()
        case kVK_ANSI_X:
            guard editor.isEditable, editor.selectedRange().length > 0 else { return true }
            performMarkedPasteboardEdit { editor.cut(nil) }
            return true
        case kVK_ANSI_V:
            guard editor.isEditable else { return true }
            editor.paste(nil)
            return true
        case kVK_ANSI_A:
            editor.selectAll(nil)
            return true
        default:
            return false
        }
    }

    private func selectableEditor() -> NSTextView? {
        guard let editor = firstResponder as? NSTextView,
            (editor as? PreviewTextView)?.canCopyCurrentSelection != false,
            editor.selectedRange().length > 0
        else { return nil }
        return editor
    }

    private func canCopySelectedText(viewModel: PaletteViewModel) -> Bool {
        selectableEditor() != nil
    }

    @discardableResult
    private func copySelectedText() -> Bool {
        guard let editor = selectableEditor() else { return false }
        performMarkedPasteboardEdit { editor.copy(nil) }
        return true
    }

    private func performMarkedPasteboardEdit(_ action: () -> Void) {
        let pasteboard = NSPasteboard.general
        let previousChangeCount = pasteboard.changeCount
        action()
        if pasteboard.changeCount != previousChangeCount {
            Paster.markCurrentPasteboardSelection()
        }
    }

    private func moveSearchFocusForTyping(_ event: NSEvent) -> Bool {
        guard let paletteViewModel,
            paletteViewModel.isSearchExpanded,
            !paletteViewModel.isNamingStack,
            Int(event.keyCode) != kVK_Space,
            startsSearchTyping(event),
            let searchField,
            searchField.isEnabled
        else { return false }

        if firstResponder === searchField.currentEditor() {
            return false
        }
        guard makeFirstResponder(searchField) else { return false }
        pendingSearchFocusRequest = nil
        return true
    }

    /// A dead key can begin with an empty or control character, so fall back to the layout's
    /// unmodified key while still rejecting navigation and function-key private-use scalars
    private func startsSearchTyping(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control]).isEmpty else {
            return false
        }
        if let characters = event.characters,
            characters.unicodeScalars.contains(where: Self.isFunctionKeyScalar)
        {
            return false
        }
        let candidates = [event.characters, event.charactersIgnoringModifiers]
        return candidates.contains { text in
            guard let text, !text.isEmpty else { return false }
            return text.unicodeScalars.allSatisfy(Self.isPrintableTypingScalar)
        }
    }

    private static func isPrintableTypingScalar(_ scalar: Unicode.Scalar) -> Bool {
        !CharacterSet.controlCharacters.contains(scalar)
            && !isFunctionKeyScalar(scalar)
    }

    private static func isFunctionKeyScalar(_ scalar: Unicode.Scalar) -> Bool {
        (0xF700...0xF8FF).contains(Int(scalar.value))
    }

    init<Content: View>(
        rootView: Content,
        mouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation }
    ) {
        self.mouseLocation = mouseLocation
        hoverActivationMouseLocation = mouseLocation()
        let panelSize = CGSize(width: Theme.Size.panelWidth, height: Theme.Size.panelHeight)
        super.init(
            contentRect: NSRect(
                x: 0, y: 0, width: panelSize.width, height: panelSize.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        acceptsMouseMovedEvents = true
        // Sit cleanly above the Dock (level 20) while remaining below native NSMenu (.popUpMenu = 101).
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isOpaque = false
        backgroundColor = .clear
        // Disable WindowServer's borderless window shadow, which creates a dark 1px rim around
        // NSGlassEffectView; instead give NSGlassEffectView transparent outer padding and a soft
        // GPU shadow path so the Liquid Glass perimeter stays luminous and clean.
        hasShadow = false
        animationBehavior = .none
        isReleasedWhenClosed = false

        let frame = NSRect(
            x: 0, y: 0, width: panelSize.width, height: panelSize.height)
        let hosting = TransparentPaletteHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]

        let glass = NSGlassEffectView(frame: .zero)
        glass.style = .regular
        glass.cornerRadius = Theme.Radius.panel
        glass.contentView = hosting
        glassView = glass

        let overlay = StackFlightOverlayView(frame: .zero)
        flightOverlay = overlay

        let shell = ShelfGlassContainerView(frame: frame, glassView: glass, flightOverlay: overlay)
        shell.autoresizingMask = [.width, .height]
        contentView = shell
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class ShelfGlassContainerView: NSView {
    private let glassView: NSGlassEffectView
    private let flightOverlay: StackFlightOverlayView

    init(frame: NSRect, glassView: NSGlassEffectView, flightOverlay: StackFlightOverlayView) {
        self.glassView = glassView
        self.flightOverlay = flightOverlay
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(glassView)
        addSubview(flightOverlay)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let padX = Theme.Size.panelShadowPadHorizontal
        let padTop = Theme.Size.panelShadowPadTop
        let padBottom = Theme.Size.panelShadowPadBottom
        let glassFrame = NSRect(
            x: padX,
            y: padBottom,
            width: max(1, bounds.width - padX * 2),
            height: max(1, bounds.height - padTop - padBottom))
        glassView.frame = glassFrame
        flightOverlay.frame = glassFrame
    }
}

/// Pure Core Animation overlay that glides a snapshot of a card along a buoyant curved arc
/// into its destination Stack pill at 120fps without triggering SwiftUI layout passes.
private final class StackFlightOverlayView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func clearActiveFlights() {
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    func launch(_ request: PaletteViewModel.StackFlightRequest) {
        guard let hostLayer = layer else { return }

        let startRect = request.startFrameInSurface
        let startCenter = CGPoint(x: startRect.midX, y: startRect.midY)
        let targetCenter = CGPoint(
            x: request.targetFrameInSurface.midX,
            y: request.targetFrameInSurface.midY)

        let cardLayer = CALayer()
        cardLayer.bounds = CGRect(origin: .zero, size: startRect.size)
        cardLayer.position = startCenter
        cardLayer.contents = request.snapshot
        cardLayer.contentsGravity = .resizeAspectFill
        cardLayer.cornerRadius = Theme.Radius.card
        cardLayer.cornerCurve = .continuous
        cardLayer.masksToBounds = false
        cardLayer.borderWidth = 1.5
        cardLayer.borderColor = request.accentColor.withAlphaComponent(0.75).cgColor
        cardLayer.shadowColor = NSColor.black.cgColor
        cardLayer.shadowOpacity = 0.24
        cardLayer.shadowRadius = 14
        cardLayer.shadowOffset = CGSize(width: 0, height: 6)

        // Wrap image inside an inner clipped layer so rounded corners and drop shadow coexist cleanly.
        let scale = window?.backingScaleFactor ?? 2
        let cgImage = request.snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let imageLayer = CALayer()
        imageLayer.frame = cardLayer.bounds
        imageLayer.contents = cgImage ?? request.snapshot
        imageLayer.contentsScale = scale
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.cornerRadius = Theme.Radius.card
        imageLayer.cornerCurve = .continuous
        imageLayer.masksToBounds = true
        cardLayer.contents = nil
        cardLayer.addSublayer(imageLayer)

        hostLayer.addSublayer(cardLayer)

        let duration: CFTimeInterval = 0.34
        let dx = targetCenter.x - startCenter.x
        let gatherPoint = CGPoint(
            x: startCenter.x + dx * 0.24,
            y: min(startCenter.y - 26, max(targetCenter.y + 42, startCenter.y - 46)))
        let controlPoint = CGPoint(
            x: startCenter.x + dx * 0.68,
            y: targetCenter.y + 18)

        let path = CGMutablePath()
        path.move(to: startCenter)
        path.addCurve(to: targetCenter, control1: gatherPoint, control2: controlPoint)

        let positionAnim = CAKeyframeAnimation(keyPath: "position")
        positionAnim.path = path
        positionAnim.calculationMode = .paced
        positionAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.0, 0.18, 1.0)

        let tiltAngle: CGFloat = dx >= 0 ? 0.09 : -0.09
        let scaleAnim = CAKeyframeAnimation(keyPath: "transform")
        scaleAnim.values = [
            NSValue(caTransform3D: CATransform3DIdentity),
            NSValue(caTransform3D: CATransform3DConcat(
                CATransform3DMakeScale(0.56, 0.56, 1),
                CATransform3DMakeRotation(tiltAngle, 0, 0, 1))),
            NSValue(caTransform3D: CATransform3DConcat(
                CATransform3DMakeScale(0.14, 0.14, 1),
                CATransform3DMakeRotation(tiltAngle * 0.35, 0, 0, 1))),
        ]
        scaleAnim.keyTimes = [0, 0.28, 1.0]
        scaleAnim.timingFunctions = [
            CAMediaTimingFunction(controlPoints: 0.2, 0, 0.2, 1),
            CAMediaTimingFunction(controlPoints: 0.32, 0, 0.2, 1),
        ]

        let opacityAnim = CAKeyframeAnimation(keyPath: "opacity")
        opacityAnim.values = [Float(1.0), Float(0.96), Float(0.92), Float(0.0)]
        opacityAnim.keyTimes = [0, 0.28, 0.78, 1.0]

        let group = CAAnimationGroup()
        group.animations = [positionAnim, scaleAnim, opacityAnim]
        group.duration = duration
        if request.delay > 0 {
            group.beginTime = cardLayer.convertTime(CACurrentMediaTime(), from: nil) + request.delay
            group.fillMode = .both
        } else {
            group.fillMode = .forwards
        }
        group.isRemovedOnCompletion = false

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            cardLayer.removeFromSuperlayer()
        }
        cardLayer.add(group, forKey: "stackGlideFlight")
        CATransaction.commit()
    }

    /// Crisp in-place collapse-and-dissolve when deleting card(s) so the removed card visibly
    /// shrinks away above the sliding neighboring cards.
    func launchDeletePoof(_ request: PaletteViewModel.CardDeletePoofRequest) {
        guard let hostLayer = layer else { return }

        let rect = request.startFrameInSurface
        let container = CALayer()
        container.bounds = CGRect(origin: .zero, size: rect.size)
        container.position = CGPoint(x: rect.midX, y: rect.midY)
        container.zPosition = 10
        container.masksToBounds = false
        container.shadowColor = NSColor.black.cgColor
        container.shadowOpacity = 0.22
        container.shadowRadius = 12
        container.shadowOffset = CGSize(width: 0, height: 5)

        let scale = window?.backingScaleFactor ?? 2
        let cgImage = request.snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let imageLayer = CALayer()
        imageLayer.frame = container.bounds
        imageLayer.contents = cgImage ?? request.snapshot
        imageLayer.contentsScale = scale
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.cornerRadius = Theme.Radius.card
        imageLayer.cornerCurve = .continuous
        imageLayer.masksToBounds = true
        container.addSublayer(imageLayer)
        hostLayer.addSublayer(container)

        let duration: CFTimeInterval = 0.27
        let scaleAnim = CAKeyframeAnimation(keyPath: "transform")
        scaleAnim.values = [
            NSValue(caTransform3D: CATransform3DIdentity),
            NSValue(caTransform3D: CATransform3DMakeScale(1.03, 1.03, 1)),
            NSValue(caTransform3D: CATransform3DMakeScale(0.42, 0.42, 1)),
        ]
        scaleAnim.keyTimes = [0, 0.16, 1.0]
        scaleAnim.timingFunctions = [
            CAMediaTimingFunction(controlPoints: 0.2, 0, 0.2, 1),
            CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1),
        ]

        let opacityAnim = CAKeyframeAnimation(keyPath: "opacity")
        opacityAnim.values = [Float(1.0), Float(1.0), Float(0.0)]
        opacityAnim.keyTimes = [0, 0.34, 1.0]
        opacityAnim.timingFunctions = [
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(controlPoints: 0.35, 0, 0.2, 1),
        ]

        let group = CAAnimationGroup()
        group.animations = [scaleAnim, opacityAnim]
        group.duration = duration
        if request.delay > 0 {
            group.beginTime = container.convertTime(CACurrentMediaTime(), from: nil) + request.delay
            group.fillMode = .both
        } else {
            group.fillMode = .forwards
        }
        group.isRemovedOnCompletion = false

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            container.removeFromSuperlayer()
        }
        container.add(group, forKey: "cardDeletePoof")
        CATransaction.commit()
    }
}

private final class TransparentPaletteHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }
}

/// Switches to an ASCII-capable (English) keyboard input source while typing in Kit's search field
/// and restores the user's previous input source as soon as search loses focus or the shelf hides.
/// Complements `NSTextInputContext.allowedInputSourceLocales` so third-party IMEs (e.g. WeType,
/// Sogou, Rime) also switch reliably.
@MainActor
private final class SearchInputSourceGuard {
    private var savedSource: TISInputSource?

    func activate() {
        guard savedSource == nil,
            let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        else { return }
        if Self.isASCIICapable(current) { return }
        guard let ascii = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue() else {
            return
        }
        savedSource = current
        TISSelectInputSource(ascii)
    }

    func restore() {
        guard let previous = savedSource else { return }
        savedSource = nil
        TISSelectInputSource(previous)
    }

    private static func isASCIICapable(_ source: TISInputSource) -> Bool {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) else {
            return false
        }
        let value = Unmanaged<CFBoolean>.fromOpaque(ptr).takeUnretainedValue()
        return CFBooleanGetValue(value)
    }
}
