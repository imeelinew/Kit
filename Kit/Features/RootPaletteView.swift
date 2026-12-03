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

    private var showActions: Bool {
        if case .actions = vm.overlay { return true }
        return false
    }

    private var showAppMenu: Bool { vm.overlay == .appMenu }
    private var showTypeFilter: Bool { vm.overlay == .typeFilter }
    private var showStackFilter: Bool { vm.overlay == .stackFilter }

    private var stackNamingRow: Int? {
        guard showStackFilter else { return nil }
        switch vm.stackNameEdit {
        case .create:
            return vm.menuActions.count - 1
        case .rename(let id):
            return vm.menuActions.firstIndex { action in
                if case .setStackFilter(let stack) = action { return stack?.id == id }
                return false
            }
        case nil:
            return nil
        }
    }

    @State private var stackControlWidth: CGFloat = 0

    @MainActor
    private var menuItems: [PopoverMenuItem] {
        vm.menuActions.map { action in
            var menuItem = PopoverMenuItem(
                action: action, target: vm.pasteTarget, kindFilter: vm.kindFilter,
                stackFilter: vm.stackFilter)
            switch action {
            case .setStackFilter(let stack):
                menuItem.hasNewItems = store.unreadStacks.contains(stack?.id)
            case .paste(let item):
                menuItem.isEnabled = menuItem.isEnabled && vm.canCopy(item)
                if let count = partialCopyableFileCount(for: item) {
                    menuItem.verbatimTitle = availableFilesTitle(
                        "Paste %@ Available Files", count: count)
                }
            case .pasteKeepingOpen(let item):
                menuItem.isEnabled = menuItem.isEnabled && vm.canCopy(item)
            case .copy(let item):
                menuItem.isEnabled = menuItem.isEnabled && vm.canCopy(item)
                if let count = partialCopyableFileCount(for: item) {
                    menuItem.verbatimTitle = availableFilesTitle(
                        "Copy %@ Available Files", count: count)
                }
            default:
                break
            }
            return menuItem
        }
    }

    var body: some View {
        let clips = vm.results
        let selected = vm.selectedItem

        return ZStack {
            if clips.isEmpty {
                EmptyResults(
                    text: isQueryEmpty && vm.kindFilter == .all && vm.stackFilter == nil
                        ? "Clipboard history is empty" : "No matching entries",
                    systemImage: "magnifyingglass"
                )
                .transition(reduceMotion ? .opacity : Theme.Motion.emptyState)
            } else {
                HStack(spacing: 0) {
                    ClipboardList(
                        results: clips,
                        resultsGeneration: vm.resultsGeneration,
                        resultsKindFilter: vm.resultsKindFilter,
                        resultsStackFilter: vm.resultsStackFilter,
                        hasMoreResults: vm.hasMoreResults,
                        selectedID: vm.selectedID,
                        query: vm.query,
                        scroll: vm.scrollIntent,
                        interactionEnabled: !vm.menuOpen && !vm.imageQuickLookOpen && vm.searchReady,
                        store: store,
                        onSelect: { vm.select($0.id) },
                        onActivate: { item in
                            guard !vm.menuOpen, vm.searchReady else { return }
                            vm.select(item.id)
                            let keepingOpen = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
                            vm.handle(keepingOpen ? .pasteKeepingOpen : .activate)
                        },
                        onActions: { item in vm.openActions(for: item.id) },
                        onLoadMore: { vm.loadMoreResults() }
                    )
                    .frame(width: Theme.Size.clipboardListWidth)
                    .mask {
                        VStack(spacing: 0) {
                            LinearGradient(
                                colors: [.clear, .black],
                                startPoint: .top, endPoint: .bottom
                            )
                            .frame(height: 12)
                            Rectangle()
                            LinearGradient(
                                colors: [.black, .clear],
                                startPoint: .top, endPoint: .bottom
                            )
                            .frame(height: 12)
                        }
                    }
                    Rectangle()
                        .fill(Theme.Colors.separator)
                        .frame(width: 1)
                    if vm.isPreviewActive {
                        ClipboardPreview(
                            item: selected, query: vm.query, vm: vm, store: store,
                            settings: settings)
                    } else {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .transition(contentTransition)
            }
        }
        .animation(reduceMotion ? nil : Theme.Motion.content, value: clips.isEmpty)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomBar(showActionGroup: selected != nil)
        }
        .overlay {
            PaletteMenuOverlay(
                overlay: vm.overlay, items: menuItems, selection: $vm.menuSelection,
                stackControlWidth: stackControlWidth, namingRow: stackNamingRow,
                namingEdit: vm.stackNameEdit, namingText: $vm.stackNameDraft,
                reduceMotion: reduceMotion, onActivate: activateMenuItem,
                onRightClick: { vm.openStackActions(at: $0) }, onClose: { vm.closeMenu() })
            .allowsHitTesting(vm.menuOpen)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.locale, settings.language.locale)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.md) {
            PaletteSearchField(text: $vm.query)
                .frame(maxWidth: .infinity)
            typeFilterControl
            stackFilterControl
        }
        .padding(.horizontal, Theme.Spacing.md * 2)
        .frame(height: Theme.Size.headerHeight)
        .padding(.top, Theme.Size.headerPadding)
        .frame(maxWidth: .infinity)
    }

    private var typeFilterControl: some View {
        Button(action: { vm.toggleTypeFilter() }) {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: vm.kindFilter.symbolName)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                Text(vm.kindFilter.title)
                    .font(Theme.Typography.bar)
                    .foregroundStyle(Color(nsColor: .labelColor))
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }
        }
        .buttonStyle(FilterButtonStyle(isPresented: showTypeFilter))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(vm.kindFilter.title)
    }

    private var stackFilterControl: some View {
        Button(action: { vm.toggleStackFilter() }) {
            HStack(spacing: Theme.Spacing.sm) {
                if vm.stackFilter == nil || vm.stackFilter == ClipboardStack.favoritesID {
                    Image(systemName: vm.stackFilter == nil ? "tray" : "star")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                }
                Text(vm.stackFilterTitle)
                    .font(Theme.Typography.bar)
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .lineLimit(1)
                    .overlay(alignment: .topTrailing) {
                        if !store.unreadStacks.isEmpty {
                            Circle()
                                .fill(Color(nsColor: .systemBlue))
                                .frame(width: 6, height: 6)
                                .offset(x: 7, y: -2)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }
        }
        .buttonStyle(FilterButtonStyle(isPresented: showStackFilter))
        .fixedSize()
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: StackControlWidthKey.self, value: proxy.size.width)
            }
        }
        .onPreferenceChange(StackControlWidthKey.self) { stackControlWidth = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(vm.stackFilterTitle))
    }

    private func bottomBar(showActionGroup: Bool) -> some View {
        HStack(spacing: 0) {
            MenuCircleButton(pressed: showAppMenu) { vm.toggleAppMenu() }
            Spacer()
            if showActionGroup {
                actionGroup
                    .transition(menuTransition(.trailing))
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .frame(height: Theme.Size.bottomBarHeight)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : Theme.Motion.content, value: showActionGroup)
    }

    @MainActor
    private var actionGroup: some View {
        HStack(spacing: 2) {
            BarButton(action: { vm.handle(.activate) }) {
                HStack(spacing: Theme.Spacing.sm) {
                    if let path = vm.pasteTarget?.iconPath {
                        MenuFileIcon(path: path)
                    }
                    primaryPasteTitle
                        .font(Theme.Typography.bar)
                        .foregroundStyle(.primary)
                    KeyCapChip(text: "↵", style: .outline)
                }
            }
            .disabled(!canPasteSelectedItem)
            BarButton(pressed: showActions, action: { vm.handle(.toggleActions) }) {
                HStack(spacing: Theme.Spacing.sm) {
                    Text("Actions")
                        .font(Theme.Typography.bar)
                        .foregroundStyle(Theme.Colors.textSecondary)
                    if let shortcut = PaletteShortcut.actions.displayString {
                        HStack(spacing: Theme.Spacing.xxs) {
                            ForEach(Array(shortcut.enumerated()), id: \.offset) { _, glyph in
                                KeyCapChip(text: String(glyph), style: .outline)
                            }
                        }
                    }
                }
            }
        }
        .padding(Theme.Spacing.xs)
        .frosted(in: Capsule())
    }

    @MainActor
    private var canPasteSelectedItem: Bool {
        vm.canPaste && (vm.selectedItem.map { vm.canCopy($0) } ?? true)
    }

    @ViewBuilder
    private var primaryPasteTitle: some View {
        if let item = vm.selectedItem,
            let count = partialCopyableFileCount(for: item)
        {
            Text("Paste \(formattedAvailableFileCount(count)) Available Files")
        } else {
            Text(vm.pasteTarget?.pasteTitle ?? LocalizedStringKey("Paste"))
        }
    }

    @MainActor
    private func partialCopyableFileCount(for item: ClipboardItem) -> Int? {
        guard let count = vm.copyableFileCount(for: item),
            count > 0,
            count < item.fileURLs.count
        else { return nil }
        return count
    }

    @MainActor
    private func formattedAvailableFileCount(_ count: Int) -> String {
        count.formatted(.number.locale(settings.language.locale))
    }

    @MainActor
    private func availableFilesTitle(_ key: String, count: Int) -> String {
        String(
            format: AppLocalization.string(key, locale: settings.language.locale),
            formattedAvailableFileCount(count))
    }

    private func activateMenuItem(_ index: Int) {
        vm.activateMenuItem(at: index)
    }

    private var contentTransition: AnyTransition {
        // Scaling the native scroll view leaves fractional geometry that AppKit rounds
        // differently on search resets and row updates, shifting the viewport by a pixel.
        // Drift and blur on exit keep 1:1 pixel geometry while the incoming rows cascade natively.
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .opacity,
                removal: .opacity.combined(with: .offset(y: -8)).combined(with: .blur(radius: 5)))
    }

    private func menuTransition(_ anchor: UnitPoint) -> AnyTransition {
        reduceMotion ? .opacity : Theme.Motion.transition(anchor: anchor)
    }
}

private struct PaletteSearchField: View {
    @Binding var text: String

    var body: some View {
        PaletteSearchInput(text: $text)
    }
}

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
        field.font = .systemFont(ofSize: 20, weight: .regular)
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
            // Let AppKit adapt the placeholder to the glass material and effective appearance.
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

private struct MenuCircleButton: View {
    var pressed: Bool = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Capsule().frame(width: 14, height: 1.5)
                Capsule().frame(width: 8, height: 1.5)
            }
            .foregroundStyle(Theme.Colors.textSecondary)
            .frame(width: Theme.Size.menuButton, height: Theme.Size.menuButton)
            .background(
                Circle().fill(pressed || hovered ? Theme.Colors.selection : Color.clear)
            )
            .contentShape(.circle)
            .scaleEffect(pressed ? 0.9 : 1)
            .animation(Theme.Motion.button, value: pressed)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .frosted(in: Circle())
    }
}

private struct FilterButtonStyle: ButtonStyle {
    let isPresented: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let active = configuration.isPressed || isPresented
        configuration.label
            .padding(.horizontal, Theme.Spacing.md)
            .frame(height: 28)
            .background {
                Capsule().fill(
                    active ? Theme.Colors.selection
                        : hovered ? Theme.Colors.rowHover : Color.clear)
            }
            .scaleEffect(active && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : Theme.Motion.button, value: active)
            .padding(Theme.Spacing.xs)
            .background {
                // Keep glass vibrancy and pointer feedback out of the readable label layer
                Capsule().fill(.clear)
                    .glassEffect(.regular.tint(Theme.Colors.glassFrost), in: Capsule())
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .onHover { hovered = $0 }
    }
}

private struct BarButton<Label: View>: View {
    var pressed: Bool = false
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            label
                .padding(.horizontal, Theme.Spacing.md)
                .frame(height: 28)
                .contentShape(Capsule())
                .background(
                    Capsule().fill(
                        pressed || hovered ? Theme.Colors.rowHover : Color.clear
                    )
                )
                .scaleEffect(pressed ? 0.97 : 1)
                .animation(Theme.Motion.button, value: pressed)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct StackControlWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct EmptyResults: View {
    let text: LocalizedStringKey
    var systemImage = "rectangle.stack"

    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tertiary)
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
