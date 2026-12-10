import AppKit
import SwiftUI

struct RootPaletteView: View {
    @Bindable var vm: PaletteViewModel
    let store: ClipboardStore
    let settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isQueryEmpty: Bool {
        vm.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var showAppMenu: Bool { vm.overlay == .appMenu }
    private var showTypeFilter: Bool { vm.overlay == .typeFilter }
    private var searchActive: Bool { vm.isSearchExpanded || !isQueryEmpty }

    var body: some View {
        let clips = vm.results

        return VStack(spacing: 0) {
            topBar
            ZStack {
                if clips.isEmpty {
                    EmptyResults(
                        text: isQueryEmpty && vm.kindFilter == .all && vm.stackFilter == nil
                            ? "Clipboard history is empty" : "No matching entries",
                        systemImage: isQueryEmpty ? "tray" : "magnifyingglass"
                    )
                    .transition(reduceMotion ? .opacity : Theme.Motion.emptyState)
                } else {
                    ClipboardCardShelf(
                        results: clips,
                        resultsGeneration: vm.resultsGeneration,
                        resultsKindFilter: vm.resultsKindFilter,
                        resultsStackFilter: vm.resultsStackFilter,
                        activeStackColor: vm.activeStack?.color,
                        resultsStackAdvances: vm.resultsStackAdvances,
                        hasMoreResults: vm.hasMoreResults,
                        selectedID: vm.selectedID,
                        query: vm.query,
                        scroll: vm.scrollIntent,
                        interactionEnabled: !vm.menuOpen && !vm.quickLookOpen && vm.searchReady,
                        store: store,
                        onSelect: { vm.select($0.id) },
                        onActivate: { item in
                            guard !vm.menuOpen, vm.searchReady else { return }
                            vm.select(item.id)
                            let keepingOpen = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
                            vm.handle(keepingOpen ? .pasteKeepingOpen : .activate)
                        },
                        onActions: { item, point in
                            vm.openActions(for: item.id, anchor: point)
                        },
                        onSelectedFrameChange: { frame in
                            vm.selectedCardFrame = frame
                        },
                        onLoadMore: { vm.loadMoreResults() }
                    )
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : Theme.Motion.content, value: clips.isEmpty)
        }
        .overlay {
            PaletteMenuHost(
                vm: vm, store: store, settings: settings, reduceMotion: reduceMotion)
        }
        .background {
            CardQuickLookHost(
                isPresented: Binding(
                    get: { vm.quickLookOpen },
                    set: { vm.quickLookOpen = $0 }
                ),
                item: vm.selectedItem,
                query: vm.query,
                cardFrame: vm.selectedCardFrame,
                vm: vm,
                store: store,
                settings: settings
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.locale, settings.language.locale)
    }

    // MARK: - Paste-Style Centered Top Bar

    private var topBar: some View {
        ZStack {
            // Left: honest paused badge only when monitoring is paused
            HStack {
                if vm.isClipboardPaused {
                    Button(action: { AppCore.shared.resumeClipboard() }) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 7, height: 7)
                            Text("Paused")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.leading, 18)

            // Center: Search + Clipboard & Stack pills + Add Stack (optically centered when fitting, scrollable on overflow)
            ViewThatFits(in: .horizontal) {
                centerStripContent
                ScrollView(.horizontal, showsIndicators: false) {
                    centerStripContent
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 64)
            .animation(reduceMotion ? nil : Theme.Motion.button, value: searchActive)
            .animation(reduceMotion ? nil : Theme.Motion.button, value: vm.kindFilter)

            // Right: `···` App Menu trigger (Paste screenshot 1)
            HStack {
                Spacer()
                MoreMenuButton(pressed: showAppMenu) {
                    vm.toggleAppMenu()
                }
            }
            .padding(.trailing, 16)
        }
        .frame(height: Theme.Size.headerHeight)
        .padding(.top, Theme.Size.headerPadding)
        .frame(maxWidth: .infinity)
    }

    private var searchControl: some View {
        HStack(spacing: 6) {
            Button(action: {
                if searchActive && isQueryEmpty {
                    vm.isSearchExpanded = false
                } else {
                    vm.expandSearch()
                }
            }) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(searchActive ? Color.primary : Color.primary.opacity(0.75))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)

            // Always mounted so typing any character (including IME composition) never drops the first keystroke.
            PaletteSearchInput(text: $vm.query)
                .frame(width: searchActive ? 176 : 0, height: 22)
                .opacity(searchActive ? 1 : 0)
                .allowsHitTesting(searchActive)

            if searchActive {
                Button(action: {
                    vm.query = ""
                    vm.isSearchExpanded = false
                }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 2)
            }
        }
        .padding(.horizontal, searchActive ? 8 : 3)
        .frame(height: 30)
        .background {
            Capsule().fill(searchActive ? Color.primary.opacity(0.09) : Color.clear)
        }
        .contentShape(Capsule())
    }

    private var typeFilterControl: some View {
        Button(action: { vm.toggleTypeFilter() }) {
            HStack(spacing: 5) {
                Image(systemName: vm.kindFilter.symbolName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(vm.kindFilter == .all ? Color.secondary : Color.accentColor)
                Text(vm.kindFilter.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.primary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                Capsule().fill(
                    showTypeFilter ? Theme.Colors.selection
                        : vm.kindFilter != .all ? Color.accentColor.opacity(0.14)
                        : Color.primary.opacity(0.06))
            )
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private var centerStripContent: some View {
        HStack(spacing: 4) {
            searchControl
            if searchActive || vm.kindFilter != .all {
                typeFilterControl
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92)))
            }
            stackTabsContent
        }
    }

    private var stackTabsContent: some View {
        HStack(spacing: 4) {
            // Primary "Clipboard" tab (all history)
            StackTabPill(
                title: AppLocalization.string("Clipboard", locale: settings.language.locale),
                isSelected: vm.stackFilter == nil,
                hasUnread: store.unreadStacks.contains(nil) && vm.stackFilter != nil,
                leading: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(vm.stackFilter == nil ? Color.primary : Color.secondary)
                },
                onTap: { vm.selectStackTab(nil) },
                onRightClick: nil
            )

            // Favorites & User Stacks
            ForEach(store.stacks) { stack in
                if vm.stackNameEdit == .rename(stack.id) {
                    InlineStackNamePill(
                        color: stack.color,
                        isFavorites: stack.isFavorites,
                        text: $vm.stackNameDraft,
                        selectAllOnMount: true
                    )
                } else {
                    StackTabPill(
                        title: stack.displayName(locale: settings.language.locale),
                        isSelected: vm.stackFilter == stack.id,
                        hasUnread: store.unreadStacks.contains(stack.id) && vm.stackFilter != stack.id,
                        leading: {
                            if stack.isFavorites {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(stack.color.swiftUIColor)
                            } else {
                                Circle()
                                    .fill(stack.color.swiftUIColor)
                                    .frame(width: 8.5, height: 8.5)
                            }
                        },
                        onTap: { vm.selectStackTab(stack.id) },
                        onRightClick: { point in
                            vm.openStackActions(stack, anchor: point)
                        }
                    )
                }
            }

            // Inline creation pill or `+` button
            if vm.stackNameEdit == .create {
                InlineStackNamePill(
                    color: ClipboardStackColor.defaultColor(for: store.stacks.count),
                    isFavorites: false,
                    text: $vm.stackNameDraft,
                    selectAllOnMount: false
                )
            } else {
                AddStackButton {
                    vm.beginInlineStackCreate()
                }
            }
        }
    }
}

// MARK: - Top Bar Subcomponents

private struct StackTabPill<Leading: View>: View {
    let title: String
    let isSelected: Bool
    let hasUnread: Bool
    @ViewBuilder let leading: () -> Leading
    let onTap: () -> Void
    let onRightClick: ((CGPoint) -> Void)?
    @State private var hovered = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                leading()
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.72))
                    .lineLimit(1)
                    .overlay(alignment: .topTrailing) {
                        if hasUnread {
                            Circle()
                                .fill(Color(nsColor: .systemBlue))
                                .frame(width: 5.5, height: 5.5)
                                .offset(x: 6, y: -1)
                        }
                    }
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background {
                Capsule().fill(
                    isSelected ? Color.primary.opacity(0.11)
                        : hovered ? Color.primary.opacity(0.055) : Color.clear
                )
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .overlay {
            if let onRightClick {
                RightClickCatcher(onRightClick: onRightClick)
            }
        }
    }
}

private struct RightClickCatcher: NSViewRepresentable {
    let onRightClick: (CGPoint) -> Void

    func makeNSView(context: Context) -> RightClickCatcherView {
        let view = RightClickCatcherView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ view: RightClickCatcherView, context: Context) {
        view.onRightClick = onRightClick
    }
}

private final class RightClickCatcherView: NSView {
    var onRightClick: ((CGPoint) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent else { return nil }
        let isSecondary = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        return isSecondary ? super.hitTest(point) : nil
    }

    override func rightMouseDown(with event: NSEvent) {
        emit(event)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { emit(event) }
    }

    private func emit(_ event: NSEvent) {
        guard let window else { return }
        let centerInWindow = convert(NSPoint(x: bounds.midX, y: bounds.minY), to: nil)
        let flipped = CGPoint(x: centerInWindow.x, y: window.frame.height - centerInWindow.y)
        onRightClick?(flipped)
    }
}

private struct InlineStackNamePill: View {
    let color: ClipboardStackColor
    let isFavorites: Bool
    @Binding var text: String
    let selectAllOnMount: Bool

    var body: some View {
        HStack(spacing: 6) {
            if isFavorites {
                Image(systemName: "star.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(color.swiftUIColor)
            } else {
                Circle()
                    .fill(color.swiftUIColor)
                    .frame(width: 8.5, height: 8.5)
            }
            InlineStackTextField(text: $text, selectAllOnMount: selectAllOnMount)
                .frame(width: 112, height: 20)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(
            Capsule()
                .fill(Color.primary.opacity(0.10))
                .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1.5))
        )
    }
}

private struct InlineStackTextField: NSViewRepresentable {
    @Binding var text: String
    let selectAllOnMount: Bool

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13, weight: .medium)
        field.textColor = .labelColor
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        field.placeholderString = AppLocalization.string("Name", locale: context.environment.locale)
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() != true, field.stringValue != text {
            field.stringValue = text
        }
        if !context.coordinator.didFocus {
            context.coordinator.didFocus = true
            let selectAll = selectAllOnMount
            DispatchQueue.main.async {
                guard let window = field.window,
                    (window as? PalettePanel)?.paletteViewModel?.isNamingStack == true,
                    window.makeFirstResponder(field)
                else { return }
                if let editor = window.fieldEditor(true, for: field) as? NSTextView {
                    editor.insertionPointColor = .textColor
                    if selectAll { editor.selectAll(nil) }
                }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var didFocus = false
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                (field.currentEditor() as? NSTextView)?.hasMarkedText() != true
            else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

private struct AddStackButton: View {
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(hovered ? Color.primary : Color.secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(hovered ? Color.primary.opacity(0.07) : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(Text("New Stack"))
    }
}

private struct MoreMenuButton: View {
    var pressed: Bool = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(pressed || hovered ? Color.primary : Color.primary.opacity(0.70))
                .frame(width: Theme.Size.menuButton, height: Theme.Size.menuButton)
                .background(
                    Circle().fill(
                        pressed ? Theme.Colors.selection
                            : hovered ? Color.primary.opacity(0.07) : Color.clear)
                )
                .contentShape(Circle())
                .scaleEffect(pressed ? 0.92 : 1)
                .animation(Theme.Motion.button, value: pressed)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(Text("Actions"))
    }
}

// MARK: - Overlay Menu Host

/// Isolates menu selection observation so hovering a menu never re-renders the card shelf.
private struct PaletteMenuHost: View {
    @Bindable var vm: PaletteViewModel
    let store: ClipboardStore
    let settings: AppSettings
    let reduceMotion: Bool

    @MainActor
    private var menuItems: [PopoverMenuItem] {
        let locale = settings.language.locale
        return vm.menuActions.enumerated().map { _, action in
            var menuItem = PopoverMenuItem(
                action: action, target: vm.pasteTarget, kindFilter: vm.kindFilter,
                stackFilter: vm.stackFilter)
            switch action {
            case .paste(let item), .copy(let item):
                menuItem.isEnabled = menuItem.isEnabled && vm.canCopy(item)
                if let count = vm.copyableFileCount(for: item), count > 0, count < item.fileURLs.count {
                    let key = if case .paste = action { "Paste %@ Available Files" } else { "Copy %@ Available Files" }
                    menuItem.verbatimTitle = String(
                        format: AppLocalization.string(key, locale: locale),
                        count.formatted(.number.locale(locale)))
                }
            case .pasteKeepingOpen(let item):
                menuItem.isEnabled = menuItem.isEnabled && vm.canCopy(item)
            default:
                break
            }
            return menuItem
        }
    }

    var body: some View {
        PaletteMenuOverlay(
            overlay: vm.overlay, isPeeking: vm.isPeekingOverlay, items: menuItems,
            selection: $vm.menuSelection, anchorPoint: vm.contextAnchorPoint,
            namingRow: nil, namingEdit: nil, namingText: .constant(""),
            reduceMotion: reduceMotion,
            onActivate: { vm.activateMenuItem(at: $0) },
            onRightClick: { _ in },
            onHoverChange: { vm.setPeekHovered($0) },
            onClose: { vm.closeMenu() }
        )
        .allowsHitTesting(vm.overlay.isOpen)
    }
}

// MARK: - Floating Card Quick Look Popover (`Space` / `⌘Y`)

private struct CardQuickLookHost: NSViewRepresentable {
    @Binding var isPresented: Bool
    let item: ClipboardItem?
    let query: String
    let cardFrame: CGRect
    let vm: PaletteViewModel
    let store: ClipboardStore
    let settings: AppSettings

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.hostView = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.sync(
            isPresented: isPresented,
            item: item,
            query: query,
            cardFrame: cardFrame,
            vm: vm,
            store: store,
            settings: settings,
            onDismiss: { [binding = _isPresented] in
                if binding.wrappedValue { binding.wrappedValue = false }
            }
        )
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.closeImmediately()
    }

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        weak var hostView: NSView?
        private var popover: NSPopover?
        private var shownItemID: ClipboardItem.ID?
        private var onDismiss: (() -> Void)?

        func sync(
            isPresented: Bool, item: ClipboardItem?, query: String, cardFrame: CGRect,
            vm: PaletteViewModel, store: ClipboardStore, settings: AppSettings,
            onDismiss: @escaping () -> Void
        ) {
            self.onDismiss = onDismiss
            guard isPresented, let item, let hostView, let window = hostView.window, window.isVisible else {
                close()
                return
            }

            let root = ClipboardPreview(
                item: item, query: query, vm: vm, store: store, settings: settings
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.locale, settings.language.locale)

            let screen = window.screen ?? NSScreen.main
            let roomAbove = screen.map { max(260, $0.visibleFrame.maxY - window.frame.maxY - 28) } ?? 420
            let popoverSize = NSSize(width: 520, height: min(440, roomAbove))

            if let popover, popover.isShown, shownItemID == item.id,
                let controller = popover.contentViewController as? NSHostingController<AnyView>
            {
                controller.rootView = AnyView(root)
                popover.contentSize = popoverSize
                return
            }

            close()

            let popover = NSPopover()
            popover.behavior = .applicationDefined
            popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            popover.delegate = self
            popover.contentSize = popoverSize
            popover.contentViewController = NSHostingController(rootView: AnyView(root))
            self.popover = popover
            self.shownItemID = item.id

            // Convert flipped window cardFrame back into hostView coordinates, anchored at card top edge.
            let targetX = cardFrame.isEmpty ? window.frame.width / 2 : cardFrame.midX
            let anchorInWindow = NSRect(
                x: min(max(40, targetX), window.frame.width - 40) - 1,
                y: window.frame.height - Theme.Size.headerHeight - Theme.Size.headerPadding - 8,
                width: 2, height: 2)
            let anchorInHost = hostView.convert(anchorInWindow, from: nil)
            popover.show(relativeTo: anchorInHost, of: hostView, preferredEdge: .maxY)
        }

        func close() {
            guard let popover else { return }
            self.popover = nil
            shownItemID = nil
            popover.close()
        }

        func closeImmediately() {
            guard let popover else { return }
            self.popover = nil
            shownItemID = nil
            popover.animates = false
            popover.close()
        }

        func popoverDidClose(_ notification: Notification) {
            guard let closed = notification.object as? NSPopover, closed === popover else { return }
            popover = nil
            shownItemID = nil
            onDismiss?()
            if let window = hostView?.window, window.isVisible {
                window.makeKey()
            }
        }
    }
}

// MARK: - Search Input & Empty State

private struct PaletteSearchInput: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSTextField {
        let field = PaletteSearchTextField(frame: .zero)
        field.delegate = context.coordinator
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13.5, weight: .regular)
        field.textColor = .labelColor
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        // The field editor owns uncommitted IME text; writing stringValue here discards it.
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() != true,
            field.stringValue != text
        {
            field.stringValue = text
        }
        let searchTitle = AppLocalization.string("Search", locale: context.environment.locale)
        if field.placeholderString != searchTitle {
            field.placeholderString = searchTitle
        }
        field.setAccessibilityLabel(searchTitle)
        (field.window as? PalettePanel)?.registerSearchField(field)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField,
                (field.currentEditor() as? NSTextView)?.hasMarkedText() != true,
                text.wrappedValue != field.stringValue
            else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

private final class PaletteSearchTextField: NSTextField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? PalettePanel)?.registerSearchField(self)
    }

    override func becomeFirstResponder() -> Bool {
        if (window as? PalettePanel)?.paletteViewModel?.isNamingStack == true {
            return false
        }
        return super.becomeFirstResponder()
    }
}

struct EmptyResults: View {
    let text: LocalizedStringKey
    var systemImage = "rectangle.stack"

    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
