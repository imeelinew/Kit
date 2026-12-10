import AppKit
import QuartzCore
import SwiftUI

/// A menu row's optional leading glyph: an SF Symbol, a color dot, or a real app icon drawn from `IconCache`.
enum PopoverMenuIcon: Equatable {
    case symbol(String)
    case file(path: String)
    case colorDot(ClipboardStackColor)

    /// Target app icon for paste rows; returns nil when unknown without any fallback icon.
    static func paste(_ target: PasteTarget?) -> PopoverMenuIcon? {
        guard let path = target?.iconPath, FileManager.default.fileExists(atPath: path) else {
            return nil
        }
        return .file(path: path)
    }
}

/// Display metadata derived from the same semantic action the palette state machine executes.
struct PopoverMenuItem: Equatable {
    let title: String
    /// User-entered stack names stay literal so they are not looked up as localization keys.
    var verbatimTitle: String? = nil
    var pasteTargetName: String? = nil
    let icon: PopoverMenuIcon?
    var shortcut: String? = nil
    var isDestructive: Bool = false
    var isEnabled = true
    var centersFilterLabel = false
    var hasNewItems = false
    var isChecked = false
    var hasSeparatorBefore = false

    @MainActor
    init(
        action: PaletteMenuAction,
        target: PasteTarget?,
        kindFilter: ClipboardKindFilter = .all,
        stackFilter: ClipboardStack.ID? = nil
    ) {
        switch action {
        case .about:
            title = "About Kit"
            icon = .symbol("info.circle")
        case .checkForUpdates:
            title = "Check for Updates"
            icon = .symbol("arrow.triangle.2.circlepath")
            isEnabled = AppCore.shared.updateService.canCheckForUpdates
        case .settings:
            title = "Settings…"
            icon = .symbol("gearshape")
            shortcut = "⌘,"
            hasSeparatorBefore = true
        case .togglePauseClipboard:
            let paused = AppCore.shared.isClipboardPaused
            title = paused ? "Resume Kit" : "Pause Kit"
            icon = .symbol(paused ? "play.circle" : "pause.circle")
            hasSeparatorBefore = true
        case .quit:
            title = "Quit Kit…"
            icon = .symbol("power")
            shortcut = "⌘Q"
            isDestructive = true
        case .paste:
            title = "Paste"
            pasteTargetName = target?.name
            icon = PopoverMenuIcon.paste(target)
            shortcut = "↵"
            isEnabled = target != nil && AppCore.shared.hasPasteTarget
        case .pasteKeepingOpen:
            title = "Paste & Keep Window Open"
            icon = PopoverMenuIcon.paste(target)
            shortcut = "⇧↵"
            isEnabled = target != nil && AppCore.shared.hasPasteTarget
        case .copy:
            title = "Copy to Clipboard"
            icon = .symbol("doc.on.doc")
            shortcut = PaletteShortcut.copyToClipboard.displayString
        case .quickLook:
            title = "Quick Look"
            icon = .symbol("eye")
            shortcut = "⌘Y"
            hasSeparatorBefore = true
        case .pinToScreen:
            title = "Pin to Screen"
            icon = .symbol("pin")
            shortcut = PaletteShortcut.pinToScreen.displayString
        case .shareImage:
            title = "Share…"
            icon = .symbol("square.and.arrow.up")
        case .revealInFinder:
            title = "Show in Finder"
            icon = .symbol("folder")
            shortcut = PaletteShortcut.showInFinder.displayString
        case .delete:
            title = "Delete Entry"
            icon = .symbol("trash")
            isDestructive = true
            shortcut = "⌃⌫"
            hasSeparatorBefore = true
        case .addToFavorites:
            title = "Add to Favorites"
            icon = .symbol("star")
            hasSeparatorBefore = true
        case .removeFromFavorites:
            title = "Remove from Favorites"
            icon = .symbol("star.slash")
        case .addToStack(let item):
            let currentStack = AppCore.shared.clipboardStore.stackID(for: item.id)
            title = currentStack == nil ? "Add to Stack" : "Move to Another Stack"
            icon = .symbol(currentStack == nil ? "rectangle.stack.badge.plus" : "arrow.left.arrow.right")
            isEnabled = AppCore.shared.clipboardStore.stacks.contains { $0.id != currentStack }
        case .removeFromStack:
            title = "Remove from Stack"
            icon = .symbol("rectangle.stack.badge.minus")
        case .assignToStack(let item, let stack):
            title = stack.isFavorites ? "Favorites" : stack.name
            verbatimTitle = stack.isFavorites ? nil : stack.name
            icon = stack.isFavorites ? .symbol("star") : .colorDot(stack.color)
            isChecked = AppCore.shared.clipboardStore.stackID(for: item.id) == stack.id
        case .setKindFilter(let filter):
            title = filter.kind?.typeLabel ?? "All Types"
            icon = .symbol(filter.symbolName)
            isChecked = filter == kindFilter
        case .setStackFilter(let stack):
            centersFilterLabel = stack == nil || stack?.isFavorites == true
            if let stack {
                title = stack.isFavorites ? "Favorites" : stack.name
                verbatimTitle = stack.isFavorites ? nil : stack.name
                icon = stack.isFavorites ? .symbol("star") : .colorDot(stack.color)
                isChecked = stackFilter == stack.id
            } else {
                title = "Clipboard"
                icon = .symbol("clock.arrow.circlepath")
                isChecked = stackFilter == nil
            }
        case .newStack:
            title = "New Stack"
            icon = .symbol("plus")
        case .renameStack:
            title = "Rename…"
            icon = .symbol("pencil")
        case .setStackColor(let stack, let color):
            title = color.title
            icon = .colorDot(color)
            isChecked = stack.color == color
            hasSeparatorBefore = color == .coral && !stack.isFavorites
        case .deleteStack:
            title = "Delete Stack…"
            icon = .symbol("trash")
            isDestructive = true
            hasSeparatorBefore = true
        }
    }
}

/// One bridge owns menu placement, dismissal, rows and naming inside the palette
struct PaletteMenuOverlay: NSViewRepresentable {
    let overlay: PaletteOverlay
    let isPeeking: Bool
    let items: [PopoverMenuItem]
    @Binding var selection: Int
    let anchorPoint: CGPoint?
    let namingRow: Int?
    let namingEdit: StackNameEdit?
    @Binding var namingText: String
    let reduceMotion: Bool
    let onActivate: (Int) -> Void
    let onRightClick: (Int) -> Void
    let onHoverChange: (Bool) -> Void
    let onClose: () -> Void

    func makeNSView(context: Context) -> PaletteMenuOverlayView { PaletteMenuOverlayView() }

    func updateNSView(_ view: PaletteMenuOverlayView, context: Context) {
        view.update(
            overlay: overlay, isPeeking: isPeeking, items: items, selection: selection,
            anchorPoint: anchorPoint, namingRow: namingRow, namingEdit: namingEdit,
            namingText: namingText, locale: context.environment.locale, reduceMotion: reduceMotion,
            onSelect: { selection = $0 }, onActivate: onActivate,
            onRightClick: onRightClick, onNameChange: { namingText = $0 },
            onHoverChange: onHoverChange, onClose: onClose)
    }
}

final class PaletteMenuOverlayView: NSView {
    private var menuView: NativePopoverMenu?
    private var placement: Int?
    private var presentedOverlay: PaletteOverlay = .none
    private var presentationPending = false
    private var presentationScheduled = false
    private var anchorPoint: CGPoint?
    private var onClose: (() -> Void)?
    private var open = false
    private var isPeeking = false
    private var reduceMotion = false
    private var dismissalMonitor: Any?
    private var dismissingButton: Int?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        if let dismissalMonitor { NSEvent.removeMonitor(dismissalMonitor) }
    }

    func update(
        overlay: PaletteOverlay, isPeeking: Bool, items: [PopoverMenuItem], selection: Int,
        anchorPoint: CGPoint?, namingRow: Int?, namingEdit: StackNameEdit?,
        namingText: String, locale: Locale, reduceMotion: Bool,
        onSelect: @escaping (Int) -> Void, onActivate: @escaping (Int) -> Void,
        onRightClick: @escaping (Int) -> Void, onNameChange: @escaping (String) -> Void,
        onHoverChange: @escaping (Bool) -> Void, onClose: @escaping () -> Void
    ) {
        self.anchorPoint = anchorPoint
        self.onClose = onClose
        self.reduceMotion = reduceMotion
        open = overlay.isOpen
        self.isPeeking = isPeeking
        layer?.backgroundColor = NSColor.black.withAlphaComponent(open && !isPeeking ? 0.001 : 0).cgColor
        let nextPlacement: Int?
        switch overlay {
        case .none: nextPlacement = nil
        case .appMenu: nextPlacement = 0
        case .actions, .addToStack: nextPlacement = 1
        case .typeFilter: nextPlacement = 2
        case .stackFilter, .stackActions: nextPlacement = 3
        }
        let changed = overlay != presentedOverlay
        if changed, let old = menuView {
            menuView = nil
            if presentationPending {
                old.removeFromSuperview()
            } else {
                PaletteMenuTransition.animate(
                    old, appearing: false, placement: placement ?? 0, reduceMotion: reduceMotion)
            }
            presentationPending = false
        }
        presentedOverlay = overlay
        placement = nextPlacement
        guard nextPlacement != nil else { return }
        if menuView == nil {
            let menuView = NativePopoverMenu()
            menuView.alphaValue = reduceMotion ? 1 : 0
            addSubview(menuView)
            self.menuView = menuView
            presentationPending = true
        }
        let layoutChanged = menuView?.update(
            isPeeking: isPeeking, items: items, selection: selection, namingRow: namingRow,
            namingEdit: namingEdit, namingText: namingText, locale: locale, onSelect: onSelect,
            onActivate: onActivate, onRightClick: nextPlacement == 3 ? onRightClick : nil,
            onNameChange: onNameChange, onHoverChange: onHoverChange) ?? true
        if layoutChanged || presentationPending {
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        schedulePresentation()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let dismissalMonitor {
            NSEvent.removeMonitor(dismissalMonitor)
            self.dismissalMonitor = nil
        }
        dismissingButton = nil
        if window != nil {
            dismissalMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp, .rightMouseUp,
                           .leftMouseDragged, .rightMouseDragged]
            ) { [weak self] event in
                let consumed = MainActor.assumeIsolated {
                    self?.consumesDismissal(event) ?? false
                }
                return consumed ? nil : event
            }
        }
        schedulePresentation()
    }

    private func consumesDismissal(_ event: NSEvent) -> Bool {
        guard let window, event.window === window else { return false }
        if dismissingButton == event.buttonNumber {
            switch event.type {
            case .leftMouseUp, .rightMouseUp:
                dismissingButton = nil
                return true
            case .leftMouseDragged, .rightMouseDragged:
                return true
            case .leftMouseDown, .rightMouseDown:
                dismissingButton = nil
            default:
                break
            }
        }
        guard open, event.type == .leftMouseDown || event.type == .rightMouseDown else {
            return false
        }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), menuView?.frame.contains(point) != true else { return false }
        if isPeeking {
            onClose?()
            return false
        }
        // SwiftUI can retain the hovered button's hit target until the pointer moves
        // Own the entire outside click before routing, including the release after closing
        dismissingButton = event.buttonNumber
        onClose?()
        return true
    }

    override func layout() {
        super.layout()
        guard let menuView, let placement else { return }
        let width = Theme.Size.menuWidth
        let maxHeight = max(120, bounds.height - 20)
        let height = min(menuView.menuHeight, maxHeight)
        let topBarBottom = Theme.Size.headerPadding + Theme.Size.headerHeight
        let pad: CGFloat = 12
        let x: CGFloat
        let y: CGFloat
        switch placement {
        case 0:
            // Top-right App Menu anchored under the `···` button (Paste style)
            x = bounds.width - width - 16
            y = topBarBottom + 2
        case 1:
            // Card context / actions menu anchored near the target card, clamped cleanly inside shelf
            let preferredX = (anchorPoint?.x ?? bounds.midX) - width / 2
            x = min(max(pad, preferredX), max(pad, bounds.width - width - pad))
            let preferredY = (anchorPoint?.y ?? topBarBottom) + 6
            y = min(max(pad, preferredY), max(pad, bounds.height - height - pad))
        case 2:
            // Type filter dropdown anchored below the search area
            let preferredX = (anchorPoint?.x ?? bounds.midX - 110) - width / 2
            x = min(max(pad, preferredX), max(pad, bounds.width - width - pad))
            y = topBarBottom + 2
        default:
            // Stack actions anchored right under the target stack tab
            let preferredX = (anchorPoint?.x ?? bounds.midX) - width / 2
            x = min(max(pad, preferredX), max(pad, bounds.width - width - pad))
            y = topBarBottom + 2
        }
        menuView.frame = NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
        schedulePresentation()
    }

    private func schedulePresentation() {
        guard presentationPending, !presentationScheduled, window != nil else { return }
        presentationScheduled = true
        // Representable updates can precede window attachment and the first layer layout
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            defer { presentationScheduled = false }
            guard presentationPending, let menuView, let placement, menuView.window != nil else { return }
            needsLayout = true
            layoutSubtreeIfNeeded()
            menuView.layoutSubtreeIfNeeded()
            guard !menuView.bounds.isEmpty else { return }
            presentationPending = false
            PaletteMenuTransition.animate(
                menuView, appearing: true, placement: placement, reduceMotion: reduceMotion)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard open, let superview else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if let menuView, menuView.frame.contains(local) {
            return menuView.hitTest(local) ?? menuView
        }
        return isPeeking ? nil : self
    }

    override func mouseDown(with event: NSEvent) { onClose?() }
    override func rightMouseDown(with event: NSEvent) { onClose?() }

}

/// Every overlay menu uses the same reversible opacity and scale transition, springing open
/// from its anchor corner and tucking back in on a quick accelerating curve
@MainActor
private enum PaletteMenuTransition {
    static func animate(_ view: NSView, appearing: Bool, placement: Int, reduceMotion: Bool) {
        guard view.window != nil, !reduceMotion, let layer = view.layer else {
            view.alphaValue = appearing ? 1 : 0
            if !appearing { view.removeFromSuperview() }
            return
        }
        let scale = appearing ? Theme.Motion.menuScale : 0.96
        let shiftY: CGFloat = -(appearing ? 6 : 4)
        let anchor = CGPoint(x: placement == 0 ? view.bounds.width : view.bounds.width / 2,
                             y: 0)
        let pivot = CGPoint(x: anchor.x - layer.anchorPoint.x * view.bounds.width,
                            y: anchor.y - layer.anchorPoint.y * view.bounds.height)
        var small = CATransform3DMakeTranslation(
            pivot.x * (1 - scale), pivot.y * (1 - scale) + shiftY, 0)
        small = CATransform3DScale(small, scale, scale, 1)
        let presentation = layer.presentation()
        let currentOpacity = presentation?.opacity ?? (appearing ? 0 : 1)
        let currentTransform = presentation?.transform ?? (appearing ? small : CATransform3DIdentity)
        let transition: CAAnimation
        if appearing {
            // Resume from wherever an interrupted close left the menu so reopening never jumps.
            let resuming = layer.animation(forKey: "paletteMenuTransition") != nil
            let opacity = Theme.Motion.spring("opacity", from: resuming ? currentOpacity : 0, to: 1)
            opacity.stiffness = Theme.Motion.springStiffness * 1.6
            opacity.damping = Theme.Motion.springDamping * 1.6
            opacity.duration = opacity.settlingDuration
            let transform = Theme.Motion.spring(
                "transform", from: NSValue(caTransform3D: resuming ? currentTransform : small),
                to: NSValue(caTransform3D: CATransform3DIdentity))
            let group = CAAnimationGroup()
            group.animations = [opacity, transform]
            group.duration = max(opacity.duration, transform.duration)
            transition = group
        } else {
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = currentOpacity
            opacity.toValue = 0
            let transform = CABasicAnimation(keyPath: "transform")
            transform.fromValue = NSValue(caTransform3D: currentTransform)
            transform.toValue = NSValue(caTransform3D: small)
            let group = CAAnimationGroup()
            group.animations = [opacity, transform]
            group.duration = Theme.Motion.exitDuration
            group.timingFunction = Theme.Motion.exitTiming
            transition = group
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            DispatchQueue.main.async {
                if !appearing { view.removeFromSuperview() }
            }
        }
        // Final model values prevent a flash when the explicit animation is removed
        view.alphaValue = appearing ? 1 : 0
        layer.transform = appearing ? CATransform3DIdentity : small
        layer.add(transition, forKey: "paletteMenuTransition")
        CATransaction.commit()
    }
}

private final class NativePopoverMenu: NSGlassEffectView {
    private let scrollView = NSScrollView()
    private let rowsView = FlippedMenuView()
    private var rows: [NativeMenuRow] = []
    private var separators: [Int: NSView] = [:]
    private var nameRow: NativeStackNameRow?
    private var namingEdit: StackNameEdit?
    private var namingRow: Int?
    override var isFlipped: Bool { true }

    private static let separatorSlotHeight: CGFloat = 9

    var menuHeight: CGFloat {
        Theme.Spacing.sm * 2 + rows.enumerated().reduce(CGFloat.zero) { result, entry in
            let sep = (entry.offset > 0 && lastItems.indices.contains(entry.offset) && lastItems[entry.offset].hasSeparatorBefore)
                ? Self.separatorSlotHeight : 0
            return result + sep + (entry.offset == namingRow ? NativeStackNameRow.rowHeight : entry.element.rowHeight)
        } + CGFloat(max(0, rows.count - 1))
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        style = .regular
        cornerRadius = Theme.Radius.menuPanel
        wantsLayer = true
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.hasHorizontalScroller = false
        scrollView.documentView = rowsView
        contentView = scrollView
        setAccessibilityElement(true)
        setAccessibilityRole(.menu)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var lastItems: [PopoverMenuItem] = []
    private var lastLocale: Locale?
    private var lastSelection: Int = -1
    private var isPeeking = false
    private var onHoverChange: ((Bool) -> Void)?
    private var pointerHovered = false

    @discardableResult
    func update(
        isPeeking: Bool, items: [PopoverMenuItem], selection: Int, namingRow: Int?,
        namingEdit: StackNameEdit?, namingText: String, locale: Locale,
        onSelect: @escaping (Int) -> Void, onActivate: @escaping (Int) -> Void,
        onRightClick: ((Int) -> Void)?, onNameChange: @escaping (String) -> Void,
        onHoverChange: @escaping (Bool) -> Void
    ) -> Bool {
        self.isPeeking = isPeeking
        self.onHoverChange = onHoverChange
        let structureChanged = rows.count != items.count
            || self.namingEdit != namingEdit || self.namingRow != namingRow
        let contentChanged = structureChanged || lastItems != items || lastLocale != locale

        if rows.count != items.count {
            rows.forEach { $0.removeFromSuperview() }
            rows = items.map { _ in
                let row = NativeMenuRow()
                rowsView.addSubview(row)
                return row
            }
        }
        for row in rows { row.isPeeking = isPeeking }
        if contentChanged {
            lastItems = items
            lastLocale = locale
            separators.values.forEach { $0.removeFromSuperview() }
            separators.removeAll()
            let reservesIcons = items.contains { $0.icon != nil }
            for (index, item) in items.enumerated() {
                if index > 0 && item.hasSeparatorBefore {
                    let line = MenuSeparatorView()
                    rowsView.addSubview(line)
                    separators[index] = line
                }
                let row = rows[index]
                row.configure(item: item, locale: locale, reservesIcons: reservesIcons)
                row.selected = index == selection
                row.onHover = { [weak self] in
                    self?.reportHover(true)
                    onSelect(index)
                }
                row.onActivate = { onActivate(index) }
                row.onRightClick = onRightClick.map { handler in { handler(index) } }
                row.isHidden = index == namingRow
            }
        } else if lastSelection != selection {
            if rows.indices.contains(lastSelection) { rows[lastSelection].selected = false }
            if rows.indices.contains(selection) { rows[selection].selected = true }
        }
        lastSelection = selection

        if self.namingEdit != namingEdit || self.namingRow != namingRow {
            nameRow?.removeFromSuperview()
            nameRow = nil
            if namingRow != nil {
                let row = NativeStackNameRow()
                rowsView.addSubview(row)
                nameRow = row
            }
        }
        self.namingEdit = namingEdit
        self.namingRow = namingRow
        nameRow?.update(text: namingText, edit: namingEdit, locale: locale, onChange: onNameChange)
        if structureChanged { needsLayout = true }
        return structureChanged
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        if !isPeeking || (event.window as? PalettePanel)?.allowsHoverSelection != false {
            reportHover(true)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if !isPeeking || (event.window as? PalettePanel)?.allowsHoverSelection != false {
            reportHover(true)
        }
    }

    override func mouseExited(with event: NSEvent) {
        reportHover(false)
    }

    private func reportHover(_ hovered: Bool) {
        guard pointerHovered != hovered else { return }
        pointerHovered = hovered
        onHoverChange?(hovered)
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        var y = Theme.Spacing.sm
        for (index, row) in rows.enumerated() {
            if let sep = separators[index] {
                sep.frame = NSRect(x: Theme.Spacing.xl, y: y + 4, width: bounds.width - Theme.Spacing.xl * 2, height: 1)
                y += Self.separatorSlotHeight
            }
            let height = index == namingRow ? NativeStackNameRow.rowHeight : row.rowHeight
            let rect = NSRect(x: Theme.Spacing.sm, y: y,
                              width: bounds.width - Theme.Spacing.sm * 2, height: height)
            row.frame = rect
            if index == namingRow { nameRow?.frame = rect }
            y += height + 1
        }
        rowsView.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height, y + Theme.Spacing.sm))
    }
}

private final class MenuSeparatorView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.withAlphaComponent(0.45).setFill()
        bounds.fill()
    }
}

private final class FlippedMenuView: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
}

private final class NativeStackNameRow: NSView, NSTextFieldDelegate {
    private let field = NSTextField(string: "")
    private var onChange: ((String) -> Void)?
    private var didFocus = false
    private var focusScheduled = false
    static var rowHeight: CGFloat { ceil(NSFont.preferredFont(forTextStyle: .body).ascender - NSFont.preferredFont(forTextStyle: .body).descender + NSFont.preferredFont(forTextStyle: .body).leading) + 16 }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .preferredFont(forTextStyle: .body)
        field.textColor = .labelColor
        field.delegate = self
        field.cell?.sendsActionOnEndEditing = false
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(text: String, edit: StackNameEdit?, locale: Locale, onChange: @escaping (String) -> Void) {
        self.onChange = onChange
        field.placeholderString = AppLocalization.string("Name", locale: locale)
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() != true, field.stringValue != text {
            field.stringValue = text
        }
        guard !didFocus, !focusScheduled else { return }
        focusScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            focusScheduled = false
            guard !didFocus, let window, (window as? PalettePanel)?.paletteViewModel?.isNamingStack == true,
                  window.makeFirstResponder(field) else { return }
            didFocus = true
            if let editor = window.fieldEditor(true, for: field) as? NSTextView {
                editor.insertionPointColor = .textColor
                if case .rename = edit { editor.selectAll(nil) }
            }
        }
    }

    override func layout() {
        super.layout()
        field.frame = bounds.insetBy(dx: 8, dy: 8)
    }

    func controlTextDidChange(_ notification: Notification) { onChange?(field.stringValue) }
}

private final class NativeMenuRow: NSControl {
    private var title = ""
    private var icon: NSImage?
    private var colorDot: NSColor?
    private var centeredLabel: CTLine?
    private var symbol = false
    private var shortcut: [String] = []
    private var hasNewItems = false
    private var checked = false
    private var destructive = false
    private var reservesIcons = false
    var isPeeking = false
    var selected = false { didSet { if oldValue != selected { needsDisplay = true } } }
    var onHover: (() -> Void)?
    var onActivate: (() -> Void)?
    var onRightClick: (() -> Void)?
    private var didTick = false
    private var lastPointerLocation = NSEvent.mouseLocation
    private let rowFont = NSFont.preferredFont(forTextStyle: .body)
    private let capFont = NSFont.preferredFont(forTextStyle: .caption1)
    var rowHeight: CGFloat {
        max(ceil(rowFont.ascender - rowFont.descender + rowFont.leading), reservesIcons ? Theme.Size.menuIcon : 0,
            !shortcut.isEmpty ? Theme.Size.keyCap : 0) + 10
    }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    func configure(item: PopoverMenuItem, locale: Locale, reservesIcons: Bool) {
        if let verbatim = item.verbatimTitle { title = verbatim }
        else if let target = item.pasteTargetName {
            title = String(format: AppLocalization.string("Paste to %@", locale: locale), target)
        } else { title = AppLocalization.string(item.title, locale: locale) }
        self.reservesIcons = reservesIcons
        destructive = item.isDestructive
        isEnabled = item.isEnabled
        hasNewItems = item.hasNewItems
        checked = item.isChecked
        shortcut = item.shortcut.map { $0.map(String.init) } ?? []
        switch item.icon {
        case .symbol(let name):
            let configuration = NSImage.SymbolConfiguration(
                pointSize: rowFont.pointSize, weight: item.centersFilterLabel ? .medium : .regular)
                .applying(.init(hierarchicalColor: destructive ? .systemRed : .secondaryLabelColor))
            icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
            colorDot = nil
            symbol = true
        case .file(let path):
            icon = IconCache.icon(forFile: path)
            colorDot = nil
            symbol = false
        case .colorDot(let stackColor):
            icon = nil
            colorDot = stackColor.nsColor
            symbol = false
        case nil:
            icon = nil
            colorDot = nil
            symbol = false
        }
        centeredLabel = item.centersFilterLabel ? CTLineCreateWithAttributedString(
            NSAttributedString(string: title, attributes: [
                .font: rowFont, .foregroundColor: NSColor.labelColor.withAlphaComponent(1)])
        ) : nil
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(title)
        let newItemsValue = hasNewItems ? AppLocalization.string("New items", locale: locale) : nil
        setAccessibilityValue(checked ? "✓" : newItemsValue)
        setAccessibilityEnabled(isEnabled)
        needsDisplay = true
    }

    private static let checkmarkImage: NSImage? = {
        let size = NSFont.preferredFont(forTextStyle: .body).pointSize
        return NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular)
                .applying(.init(hierarchicalColor: .secondaryLabelColor)))
    }()
    private static let truncatingParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    override func draw(_ dirtyRect: NSRect) {
        if selected {
            NSColor.labelColor.withAlphaComponent(0.10).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: Theme.Radius.menuRow, yRadius: Theme.Radius.menuRow).fill()
        }
        let opacity: CGFloat = isEnabled ? 1 : 0.5
        if let colorDot {
            let dotSize: CGFloat = 10
            let dotRect = NSRect(x: 8 + (20 - dotSize) / 2, y: (bounds.height - dotSize) / 2, width: dotSize, height: dotSize)
            colorDot.withAlphaComponent(opacity).setFill()
            NSBezierPath(ovalIn: dotRect).fill()
        } else if let icon {
            let rect = NSRect(x: 8, y: (bounds.height - 20) / 2, width: 20, height: 20)
            if symbol {
                // Symbol images retain their configured hierarchy when drawn at their natural aspect ratio
                let size = icon.size
                let scale = min(1, rect.width / size.width, rect.height / size.height)
                let originY = rect.midY - size.height * scale / 2
                let fitted = NSRect(x: rect.midX - size.width * scale / 2,
                                    y: centeredLabel == nil ? originY : ceil(originY) - 1,
                                    width: size.width * scale, height: size.height * scale)
                icon.draw(in: fitted, from: .zero, operation: .sourceOver, fraction: opacity,
                          respectFlipped: true, hints: nil)
            } else {
                icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: opacity,
                          respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            }
        }
        var trailing = bounds.width - 8
        if checked {
            if let image = Self.checkmarkImage {
                image.draw(in: NSRect(x: trailing - 10 - image.size.width / 2,
                    y: (bounds.height - image.size.height) / 2, width: image.size.width, height: image.size.height),
                    from: .zero, operation: .sourceOver, fraction: opacity, respectFlipped: true, hints: nil)
            }
            trailing -= 26
        } else {
            for glyph in shortcut.reversed() {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: capFont, .foregroundColor: NSColor.labelColor.withAlphaComponent(0.60 * opacity)]
                let size = (glyph as NSString).size(withAttributes: attributes)
                let width = max(18, size.width + 8)
                let rect = NSRect(x: trailing - width, y: (bounds.height - 18) / 2, width: width, height: 18)
                NSColor.labelColor.withAlphaComponent(0.20 * opacity).setStroke()
                let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 5.5, yRadius: 5.5)
                path.lineWidth = 1
                path.stroke()
                (glyph as NSString).draw(at: NSPoint(x: rect.midX - size.width / 2,
                    y: rect.midY - size.height / 2 + (glyph == "↵" ? 1.1 : 0)), withAttributes: attributes)
                trailing -= width + 2
            }
            if !shortcut.isEmpty { trailing -= 4 }
        }
        let leading: CGFloat = reservesIcons ? 34 : 8
        if hasNewItems {
            let ink = centeredLabel.map { CTLineGetBoundsWithOptions($0, .useGlyphPathBounds) }
            let titleEnd = ink?.maxX ?? (title as NSString).size(withAttributes: [.font: rowFont]).width
            let titleTop = bounds.midY - (ink?.height ?? rowFont.capHeight) / 2
            let dotX = min(leading + ceil(titleEnd) + 1, trailing - 6)
            NSColor.systemBlue.setFill()
            NSBezierPath(ovalIn: NSRect(x: dotX, y: floor(titleTop) - 3, width: 6, height: 6)).fill()
            trailing -= 12
        }
        if let centeredLabel, let context = NSGraphicsContext.current?.cgContext {
            // Use visible glyph bounds so fallback CJK fonts and Latin descenders share the icon axis
            let ink = CTLineGetBoundsWithOptions(centeredLabel, .useGlyphPathBounds)
            context.saveGState()
            context.translateBy(x: leading, y: bounds.midY + ink.midY)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(centeredLabel, context)
            context.restoreGState()
            return
        }
        let height = ceil(rowFont.ascender - rowFont.descender + rowFont.leading)
        (title as NSString).draw(in: NSRect(x: leading, y: (bounds.height - height) / 2,
            width: max(0, trailing - leading), height: height), withAttributes: [
                .font: rowFont, .foregroundColor: (destructive ? NSColor.systemRed : .labelColor).withAlphaComponent(opacity),
                .paragraphStyle: Self.truncatingParagraph])
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hover(event) }
    override func mouseMoved(with event: NSEvent) { hover(event) }
    override func mouseExited(with event: NSEvent) {
        didTick = false
        lastPointerLocation = NSEvent.mouseLocation
    }

    private func hover(_ event: NSEvent) {
        guard isEnabled else { return }
        let panel = event.window as? PalettePanel
        if isPeeking, panel?.allowsHoverSelection == false { return }
        onHover?()
        let location = NSEvent.mouseLocation
        guard !didTick, location != lastPointerLocation,
              event.type == .mouseMoved || event.type == .mouseEntered,
              let panel, panel.allowsHoverSelection else { return }
        didTick = true
        PaletteHaptics.tick()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if event.modifierFlags.contains(.control) { onRightClick?(); return }
        guard let window else { return }
        // Match a plain button by activating only when the pointer is released inside the row
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp {
                if bounds.contains(convert(next.locationInWindow, from: nil)) { onActivate?() }
                return
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) { if isEnabled { onRightClick?() } }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onActivate?()
        return true
    }
}

/// App icons outside the menu keep the existing SwiftUI bar rendering
struct MenuFileIcon: View {
    let path: String

    var body: some View {
        Image(nsImage: IconCache.icon(forFile: path))
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .frame(width: Theme.Size.menuIcon, height: Theme.Size.menuIcon)
    }
}
