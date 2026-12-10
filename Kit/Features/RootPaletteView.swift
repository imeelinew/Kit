import AppKit
import ImageIO
import SwiftUI

struct RootPaletteView: View {
    @Bindable var vm: PaletteViewModel
    let store: ClipboardStore
    let settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchHovered = false

    private var isQueryEmpty: Bool {
        vm.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var searchActive: Bool { vm.isSearchExpanded || !isQueryEmpty }

    var body: some View {
        let clips = vm.results

        return VStack(spacing: 0) {
            topBar
            ZStack {
                if clips.isEmpty {
                    EmptyResults(
                        text: isQueryEmpty && vm.kindFilter == .all
                            ? "No items" : "No matching entries",
                        systemImage: isQueryEmpty && vm.kindFilter == .all ? "tray" : "magnifyingglass"
                    )
                    .transition(reduceMotion ? .opacity : Theme.Motion.emptyState)
                } else {
                    ClipboardCardShelf(
                        results: clips,
                        resultsGeneration: vm.resultsGeneration,
                        resultsKindFilter: vm.resultsKindFilter,
                        resultsStackFilter: vm.resultsStackFilter,
                        activeStackColor: vm.resultsStackColor,
                        resultsStackAdvances: vm.resultsStackAdvances,
                        hasMoreResults: vm.hasMoreResults,
                        selectedID: vm.selectedID,
                        commandHeld: vm.isCommandHeld,
                        holdToPaste: settings.holdToPaste,
                        stackMembershipVersion: store.stackMembershipVersion,
                        pasteFlashEvent: vm.pasteFlashEvent,
                        query: vm.query,
                        scroll: vm.scrollIntent,
                        interactionEnabled: !vm.menuOpen && !vm.quickLookOpen && vm.searchReady,
                        store: store,
                        onSelect: { vm.select($0.id) },
                        onActivate: { item, keepingOpen in
                            guard !vm.menuOpen, vm.searchReady else { return }
                            vm.select(item.id)
                            vm.handle(keepingOpen ? .pasteKeepingOpen : .activate)
                        },
                        onActions: { item, point in
                            vm.openActions(for: item.id, anchor: point)
                        },
                        onSelectedFrameChange: { frame in
                            vm.selectedCardFrame = frame
                        },
                        onRegisterSnapshotProvider: { provider in
                            vm.cardSnapshotProvider = provider
                        },
                        onExternalDragCompleted: { itemID in
                            vm.recordExternalDragSuccess(for: itemID)
                            vm.dismissShelfAfterExternalDrag()
                        },
                        onLoadMore: { vm.loadMoreResults() }
                    )
                    .transition(.opacity)
                }
            }
            .overlay(alignment: .top) {
                if let toast = vm.keepOpenPasteFeedback {
                    KeepOpenPasteToast(
                        feedback: toast,
                        locale: settings.language.locale
                    )
                    .padding(.top, 4)
                    .allowsHitTesting(false)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.92)).combined(with: .offset(y: -4))
                    )
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84), value: vm.keepOpenPasteFeedback != nil)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : Theme.Motion.content, value: clips.isEmpty)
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

    // MARK: - Paste-Style Centered Top Bar (System Liquid Glass)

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
                        .frame(height: 28)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Capsule())
                }
                Spacer()
            }
            .padding(.leading, 18)

            // Center: Search + Type Filter + Clipboard & Stack pills + Add Stack
            ViewThatFits(in: .horizontal) {
                centerStripContent
                ScrollView(.horizontal, showsIndicators: false) {
                    centerStripContent
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 64)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.84), value: searchActive)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.84), value: vm.kindFilter)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.84), value: vm.stackNameEdit)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86), value: vm.stackFilter)

            // Right: `···` native macOS App Menu trigger
            HStack {
                Spacer()
                MoreMenuButton { anchor in
                    vm.toggleAppMenu(anchor: anchor)
                }
            }
            .padding(.trailing, 16)
        }
        .frame(height: Theme.Size.headerHeight)
        .padding(.top, Theme.Size.headerPadding)
        .frame(maxWidth: .infinity)
    }

    private var centerStripContent: some View {
        // Default spacing: 0 batches Liquid Glass passes without gooey-merging adjacent pills.
        GlassEffectContainer {
            HStack(spacing: 10) {
                searchControl
                if searchActive || vm.kindFilter != .all {
                    typeFilterControl
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92)))
                }
                stackTabsContent
            }
        }
    }

    private var searchControl: some View {
        HStack(spacing: searchActive ? 6 : 0) {
            Button(action: {
                if searchActive && isQueryEmpty {
                    vm.isSearchExpanded = false
                } else {
                    vm.expandSearch()
                }
            }) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(searchActive || searchHovered ? Color.primary : Color.primary.opacity(0.75))
                    .frame(width: searchActive ? 24 : 28, height: searchActive ? 24 : 28)
                    .background(
                        Circle().fill(!searchActive && searchHovered ? Color.primary.opacity(0.07) : Color.clear)
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { searchHovered = $0 }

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
                .transition(.opacity)
            }
        }
        .padding(.horizontal, searchActive ? 10 : 1)
        .frame(height: 30)
        .glassEffect(searchActive ? .regular.interactive() : .identity, in: Capsule())
        .contentShape(Capsule())
        .background(AnchorResolver { view in
            (view.window as? PalettePanel)?.registerSearchPillView(view)
        })
    }

    private var typeFilterControl: some View {
        TypeFilterPillButton(
            symbolName: vm.kindFilter.symbolName,
            title: vm.kindFilter.title,
            isActive: vm.kindFilter != .all,
            onPress: { anchor in
                vm.toggleTypeFilter(anchor: anchor)
            }
        )
        .background(AnchorResolver { view in
            (view.window as? PalettePanel)?.registerTypeFilterPillView(view)
        })
        .fixedSize()
    }

    private var stackTabsContent: some View {
        HStack(spacing: 8) {
            // Primary "Clipboard" tab (all history)
            StackTabPill(
                title: AppLocalization.string("Clipboard", locale: settings.language.locale),
                isSelected: vm.stackFilter == nil,
                unreadCount: vm.stackFilter != nil ? store.unreadCount(for: nil) : 0,
                accentColor: Color(nsColor: .systemBlue),
                isDropTarget: false,
                isBouncing: false,
                leading: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(Color.primary)
                },
                onResolveAnchor: nil,
                onTap: { vm.selectStackTab(nil) },
                onRightClick: nil
            )

            // Favorites (yellow star + yellow headers) & User Stacks
            ForEach(store.stacks) { stack in
                if vm.stackNameEdit == .rename(stack.id) {
                    InlineStackNamePill(
                        color: stack.color,
                        isFavorites: stack.isFavorites,
                        text: $vm.stackNameDraft,
                        selectAllOnMount: true
                    )
                    .transition(.identity)
                } else {
                    StackTabPill(
                        title: stack.displayName(locale: settings.language.locale),
                        isSelected: vm.stackFilter == stack.id,
                        unreadCount: vm.stackFilter != stack.id ? store.unreadCount(for: stack.id) : 0,
                        accentColor: stack.isFavorites
                            ? ClipboardStackColor.amber.swiftUIColor
                            : stack.color.swiftUIColor,
                        isDropTarget: vm.hoveredDropStackID == stack.id,
                        isBouncing: vm.bouncingStackID == stack.id,
                        leading: {
                            if stack.isFavorites {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(ClipboardStackColor.amber.swiftUIColor)
                            } else {
                                Circle()
                                    .fill(stack.color.swiftUIColor)
                                    .frame(width: 8.5, height: 8.5)
                            }
                        },
                        onResolveAnchor: { view in
                            vm.registerStackTabView(view, for: stack.id)
                        },
                        onTap: { vm.selectStackTab(stack.id) },
                        onRightClick: stack.isFavorites ? nil : { point in
                            vm.openStackActions(stack, anchor: point)
                        }
                    )
                }
            }

            // Unified single-identity slot: morphs cleanly between `+` and the Liquid Glass creation pill
            // without leaving a detached outgoing glass capsule on cancel.
            NewStackSlot(
                isCreating: vm.stackNameEdit == .create,
                color: vm.stackCreateColor,
                text: $vm.stackNameDraft,
                onBeginCreate: { vm.beginInlineStackCreate() },
                onPickColor: { anchor in vm.openStackCreateColorPicker(anchor: anchor) }
            )
        }
    }
}

// MARK: - Top Bar Subcomponents

private struct StackTabPill<Leading: View>: View {
    let title: String
    let isSelected: Bool
    let unreadCount: Int
    let accentColor: Color
    let isDropTarget: Bool
    let isBouncing: Bool
    @ViewBuilder let leading: () -> Leading
    let onResolveAnchor: ((NSView) -> Void)?
    let onTap: () -> Void
    let onRightClick: ((CGPoint) -> Void)?
    @State private var hovered = false

    private var activeScale: CGFloat {
        if isDropTarget { return 1.08 }
        if isBouncing { return 1.07 }
        return 1.0
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                leading()
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                if unreadCount > 0 {
                    Text(unreadCount > 99 ? "99+" : "\(unreadCount)")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, unreadCount >= 10 ? 4.5 : 0)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color(nsColor: .systemBlue))
                        )
                        .contentTransition(.numericText())
                        .transition(.scale(scale: 0.35).combined(with: .opacity))
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, unreadCount > 0 ? 8 : 12)
            .frame(height: 30)
            .background {
                if isDropTarget {
                    Capsule().fill(accentColor.opacity(0.18))
                } else if !isSelected && hovered {
                    Capsule().fill(Color.primary.opacity(0.055))
                }
            }
            .overlay {
                if isDropTarget {
                    Capsule()
                        .strokeBorder(accentColor.opacity(0.75), lineWidth: 1.5)
                }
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
        .background {
            if let onResolveAnchor {
                AnchorResolver(onResolve: onResolveAnchor)
            }
        }
        .glassEffect(isSelected || isDropTarget ? .regular.interactive() : .identity, in: Capsule())
        .scaleEffect(activeScale)
        .animation(.spring(response: 0.24, dampingFraction: 0.68), value: isDropTarget)
        .animation(.spring(response: 0.22, dampingFraction: 0.56), value: isBouncing)
        .animation(.spring(response: 0.26, dampingFraction: 0.78), value: unreadCount)
    }
}

private struct KeepOpenPasteToast: View {
    let feedback: PaletteViewModel.KeepOpenPasteFeedback
    let locale: Locale

    private var labelText: String {
        if let target = feedback.targetName, !target.isEmpty {
            return String(
                format: AppLocalization.string("Pasted to %@", locale: locale),
                target)
        }
        return AppLocalization.string("Pasted", locale: locale)
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color(red: 0.16, green: 0.78, blue: 0.36))
            Text(labelText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if feedback.count > 1 {
                Text("· \(feedback.count)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 26)
        .glassEffect(.regular, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }
}

private struct TypeFilterPillButton: View {
    let symbolName: String
    let title: LocalizedStringKey
    let isActive: Bool
    let onPress: (CGPoint) -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbolName)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(Color.primary)
            Text(title)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Color.primary)
            Image(systemName: "chevron.down")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Color.secondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Capsule().fill(hovered ? Color.primary.opacity(0.045) : Color.clear))
        .contentShape(Capsule())
        .glassEffect(.regular, in: Capsule())
        .onHover { hovered = $0 }
        .overlay {
            MenuMouseDownTrigger(alignTrailing: false, verticalGap: 6, onPress: onPress)
        }
    }
}

private struct MenuMouseDownTrigger: NSViewRepresentable {
    let alignTrailing: Bool
    let verticalGap: CGFloat
    let onPress: (CGPoint) -> Void

    func makeNSView(context: Context) -> MenuMouseDownTriggerView {
        let view = MenuMouseDownTriggerView()
        view.alignTrailing = alignTrailing
        view.verticalGap = verticalGap
        view.onPress = onPress
        return view
    }

    func updateNSView(_ view: MenuMouseDownTriggerView, context: Context) {
        view.alignTrailing = alignTrailing
        view.verticalGap = verticalGap
        view.onPress = onPress
    }
}

private final class MenuMouseDownTriggerView: NSView {
    var alignTrailing = false
    var verticalGap: CGFloat = 6
    var onPress: ((CGPoint) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDown else { return nil }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else {
            onPress?(.zero)
            return
        }
        let surface = (window as? PalettePanel)?.glassSurfaceView
        let edgeX = alignTrailing ? bounds.maxX : bounds.minX
        let bottomEdge = convert(NSPoint(x: edgeX, y: bounds.minY), to: surface)
        let height = surface?.bounds.height ?? window.frame.height
        let flipped = CGPoint(x: bottomEdge.x, y: height - bottomEdge.y + verticalGap)
        onPress?(flipped)
    }
}

private struct AnchorResolver: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> AnchorResolverView {
        let view = AnchorResolverView(frame: .zero)
        view.onResolve = onResolve
        return view
    }

    func updateNSView(_ nsView: AnchorResolverView, context: Context) {
        nsView.onResolve = onResolve
        if nsView.window != nil { onResolve(nsView) }
    }
}

private final class AnchorResolverView: NSView {
    var onResolve: ((NSView) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onResolve?(self) }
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
        let surface = (window as? PalettePanel)?.glassSurfaceView
        let bottomLeading = convert(NSPoint(x: bounds.minX, y: bounds.minY), to: surface)
        let height = surface?.bounds.height ?? window.frame.height
        let flipped = CGPoint(x: bottomLeading.x, y: height - bottomLeading.y + 4)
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
            if !isFavorites {
                Circle()
                    .fill(color.swiftUIColor)
                    .frame(width: 8.5, height: 8.5)
            }
            InlineStackTextField(text: $text, selectAllOnMount: selectAllOnMount)
                .frame(width: 112, height: 20)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(AnchorResolver { view in
            (view.window as? PalettePanel)?.registerStackNamePillView(view)
        })
        .glassEffect(.regular.interactive(), in: Capsule())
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
        field.font = .systemFont(ofSize: 13, weight: .regular)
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

private struct NewStackSlot: View {
    let isCreating: Bool
    let color: ClipboardStackColor
    @Binding var text: String
    let onBeginCreate: () -> Void
    let onPickColor: (CGPoint) -> Void
    @State private var hovered = false
    @State private var dotHovered = false

    var body: some View {
        HStack(spacing: isCreating ? 5 : 0) {
            if isCreating {
                ZStack {
                    Circle()
                        .fill(dotHovered ? color.swiftUIColor.opacity(0.22) : Color.clear)
                        .frame(width: 18, height: 18)
                    Circle()
                        .fill(color.swiftUIColor)
                        .frame(width: 9, height: 9)
                }
                .frame(width: 18, height: 18)
                .contentShape(Circle())
                .onHover { dotHovered = $0 }
                .overlay {
                    MenuMouseDownTrigger(alignTrailing: false, verticalGap: 6, onPress: onPickColor)
                }
                .help(Text("Color"))
                .transition(.identity)

                InlineStackTextField(text: $text, selectAllOnMount: false)
                    .frame(width: 112, height: 20)
                    .transition(.identity)
            } else {
                Button(action: onBeginCreate) {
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
                .transition(.identity)
            }
        }
        .padding(.leading, isCreating ? 8 : 1)
        .padding(.trailing, isCreating ? 12 : 1)
        .frame(height: 30)
        .glassEffect(isCreating ? .regular.interactive() : .identity, in: Capsule())
        .contentShape(Capsule())
        .background(AnchorResolver { view in
            if isCreating {
                (view.window as? PalettePanel)?.registerStackNamePillView(view)
            }
        })
    }
}

private struct MoreMenuButton: View {
    let onTap: (CGPoint?) -> Void
    @State private var hovered = false

    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(hovered ? Color.primary : Color.primary.opacity(0.72))
            .frame(width: Theme.Size.menuButton, height: Theme.Size.menuButton)
            .background(Circle().fill(hovered ? Color.primary.opacity(0.07) : Color.clear))
            .contentShape(Circle())
            .onHover { hovered = $0 }
            .overlay {
                MenuMouseDownTrigger(alignTrailing: true, verticalGap: 4) { anchor in
                    onTap(anchor)
                }
            }
            .accessibilityLabel(Text("Actions"))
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

            let screen = window.screen ?? NSScreen.main
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
            let backing = screen?.backingScaleFactor ?? 2
            let roomAbove = max(220, visible.maxY - window.frame.maxY - 28)
            let maxWidth = max(240, visible.width - 48)

            let popoverSize: NSSize
            let root: AnyView

            if item.hasImagePreview, let imageURL = store.imageURL(for: item) {
                let pixel = Self.imagePixelSize(at: imageURL)
                    ?? vm.preparedPreview?.details.pixelSize
                    ?? CGSize(width: 1200, height: 900)
                let naturalW = max(pixel.width / backing, 1)
                let naturalH = max(pixel.height / backing, 1)
                let scale = min(maxWidth / naturalW, roomAbove / naturalH, 1.5)
                let fitted = NSSize(
                    width: max(180, (naturalW * scale).rounded(.down)),
                    height: max(120, (naturalH * scale).rounded(.down)))
                let highlights = ImageSearchHighlightPayload.cached(for: imageURL)?
                    .layout.matchingBounds(query: query) ?? []
                let version = ImageThumbnail.fileVersion(for: imageURL)
                popoverSize = fitted
                root = AnyView(
                    ImageQuickLookContent(
                        url: imageURL, size: fitted, highlights: highlights, sourceVersion: version
                    )
                    .environment(\.locale, settings.language.locale)
                )
            } else {
                let payload = (vm.preparedPreview?.matches(item) == true ? vm.preparedPreview : nil)
                    ?? ClipboardPreviewPayload.cached(for: item)
                popoverSize = Self.textQuickLookSize(
                    for: item, terminalText: payload?.terminalText,
                    visibleFrame: visible, maxWidth: maxWidth, maxHeight: roomAbove)
                root = AnyView(
                    ClipboardQuickLookContent(
                        item: item, query: query, vm: vm, store: store, settings: settings
                    )
                    .environment(\.locale, settings.language.locale)
                )
            }

            if let popover, popover.isShown, shownItemID == item.id,
                let controller = popover.contentViewController as? NSHostingController<AnyView>
            {
                controller.rootView = root
                popover.contentSize = popoverSize
                return
            }

            close()

            let popover = NSPopover()
            popover.behavior = .applicationDefined
            popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            popover.delegate = self
            popover.contentSize = popoverSize
            popover.contentViewController = NSHostingController(rootView: root)
            self.popover = popover
            self.shownItemID = item.id

            let surface = (window as? PalettePanel)?.glassSurfaceView ?? hostView
            let targetX = cardFrame.isEmpty ? surface.bounds.width / 2 : cardFrame.midX
            let anchorInSurface = NSRect(
                x: min(max(40, targetX), surface.bounds.width - 40) - 1,
                y: surface.bounds.height - Theme.Size.headerHeight - Theme.Size.headerPadding - 8,
                width: 2, height: 2)
            let anchorInHost = hostView.convert(anchorInSurface, from: surface)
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

        /// Mirrors `PinnedTextContent.initialFrame` so Quick Look and Pinned Preview render
        /// the same text / terminal layout with identical line widths and formatting.
        private static func textQuickLookSize(
            for item: ClipboardItem, terminalText: TerminalTextLayout?,
            visibleFrame: CGRect, maxWidth: CGFloat, maxHeight: CGFloat
        ) -> NSSize {
            let source = item.text ?? ""
            let effectiveTerminal: TerminalTextLayout?
            if let terminalText {
                effectiveTerminal = terminalText
            } else if ClipboardTextClassifier.preservesTerminalLayout(for: item, text: source) {
                effectiveTerminal = TerminalTextLayout(source)
            } else {
                effectiveTerminal = nil
            }
            let pinned = PinnedTextContent.initialFrame(
                text: source, kind: item.kind, terminalText: effectiveTerminal,
                visibleFrame: visibleFrame)
            // Quick Look has symmetric 16pt top/bottom padding vs PinnedTextContent's 42pt top header + 14pt bottom.
            let width = min(max(pinned.width + 4, 200), maxWidth)
            let height = min(max(pinned.height - 24, 84), maxHeight)
            return NSSize(width: width, height: height)
        }

        private static func imagePixelSize(at url: URL) -> CGSize? {
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
                let props = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
                let w = props[kCGImagePropertyPixelWidth] as? CGFloat,
                let h = props[kCGImagePropertyPixelHeight] as? CGFloat,
                w > 0, h > 0
            else { return nil }
            return CGSize(width: w, height: h)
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
        guard let vm = (window as? PalettePanel)?.paletteViewModel,
            vm.isSearchExpanded, !vm.isNamingStack
        else { return false }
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
