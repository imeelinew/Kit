import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

@MainActor
@Observable
final class SettingsNavigationModel {
    var selectedTab: SettingsTab = .general
    var searchQuery: String = ""
    private var backStack: [SettingsTab] = []
    private var forwardStack: [SettingsTab] = []

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func select(_ tab: SettingsTab, recordHistory: Bool = true) {
        guard tab != selectedTab else { return }
        if recordHistory {
            backStack.append(selectedTab)
            forwardStack.removeAll()
        }
        selectedTab = tab
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(selectedTab)
        selectedTab = previous
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(selectedTab)
        selectedTab = next
    }
}

@MainActor
final class KitSettingsWindowController: NSObject, NSWindowDelegate {
    private unowned let core: AppCore
    private let activationPolicy: ActivationPolicyCoordinator
    private let navigation = SettingsNavigationModel()
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    init(core: AppCore, activationPolicy: ActivationPolicyCoordinator) {
        self.core = core
        self.activationPolicy = activationPolicy
        super.init()
    }

    var isVisible: Bool { window?.isVisible == true }

    func show(tab: SettingsTab = .general) {
        if window == nil { makeWindow() }
        navigation.select(tab, recordHistory: false)
        navigation.searchQuery = ""
        guard let window else { return }
        clampWindowFrame(window)
        lockSidebar(in: window)
        window.title = AppLocalization.string(tab.localizationKey, locale: core.settings.language.locale)
        activationPolicy.acquire("settings")
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let window else { return }
            self?.lockSidebar(in: window)
            window.makeFirstResponder(nil)
        }
    }

    func focus() {
        guard let window else { return }
        window.title = AppLocalization.string(
            navigation.selectedTab.localizationKey, locale: core.settings.language.locale)
        activationPolicy.acquire("settings")
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() {
        let root = KitSettingsRootView(
            navigation: navigation,
            core: core,
            settings: core.settings
        )
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = []

        // Hosting SwiftUI NavigationSplitView + .toolbar inside NSHostingController as
        // contentViewController enables authentic macOS 27 Tahoe window chrome: taller inset
        // traffic lights, floating Liquid Glass sidebar, and native Liquid Glass toolbar pills.
        let window = KitSettingsWindow(contentViewController: hosting)
        window.delegate = self
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.titleVisibility = .visible
        window.title = AppLocalization.string(
            navigation.selectedTab.localizationKey, locale: core.settings.language.locale)
        window.setContentSize(Self.defaultSize)
        window.contentMinSize = Self.minWindowSize
        window.contentMaxSize = Self.maxWindowSize
        window.minSize = Self.minWindowSize
        window.maxSize = Self.maxWindowSize
        window.collectionBehavior = [.fullScreenNone, .fullScreenDisallowsTiling]
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.isReleasedWhenClosed = false

        if !window.setFrameUsingName("KitSettingsWindowV4") {
            window.center()
        }
        clampWindowFrame(window)
        window.setFrameAutosaveName("KitSettingsWindowV4")

        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.activationPolicy.release("settings")
            }
        }
        self.window = window
    }

    static let defaultSize = NSSize(width: 780, height: 560)
    static let minWindowSize = NSSize(width: 720, height: 480)
    static let maxWindowSize = NSSize(width: 960, height: 760)

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(
            width: min(max(frameSize.width, Self.minWindowSize.width), Self.maxWindowSize.width),
            height: min(max(frameSize.height, Self.minWindowSize.height), Self.maxWindowSize.height)
        )
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        lockSidebar(in: window)
    }

    private func clampWindowFrame(_ window: NSWindow) {
        var frame = window.frame
        let clampedW = min(max(frame.width, Self.minWindowSize.width), Self.maxWindowSize.width)
        let clampedH = min(max(frame.height, Self.minWindowSize.height), Self.maxWindowSize.height)
        if abs(clampedW - frame.width) > 0.5 || abs(clampedH - frame.height) > 0.5 {
            let oldTop = frame.maxY
            frame.size = NSSize(width: clampedW, height: clampedH)
            frame.origin.y = oldTop - clampedH
            window.setFrame(frame, display: false)
        }
    }

    /// Locks the underlying AppKit `NSSplitViewController` so the sidebar can never collapse
    /// via divider drags, window resizing, or system menu actions.
    private func lockSidebar(in window: NSWindow) {
        guard let rootVC = window.contentViewController else { return }
        func visit(_ vc: NSViewController) {
            if let splitVC = vc as? NSSplitViewController, let sidebarItem = splitVC.splitViewItems.first {
                sidebarItem.canCollapse = false
                sidebarItem.canCollapseFromWindowResize = false
                sidebarItem.minimumThickness = 212
                sidebarItem.maximumThickness = 248
                if sidebarItem.isCollapsed {
                    sidebarItem.isCollapsed = false
                }
                if splitVC.splitViewItems.count > 1 {
                    splitVC.splitViewItems[1].minimumThickness = 500
                }
            }
            for child in vc.children {
                visit(child)
            }
        }
        visit(rootVC)
    }
}

// MARK: - Native macOS 27 NavigationSplitView Settings Shell

private struct KitSettingsRootView: View {
    @Bindable var navigation: SettingsNavigationModel
    let core: AppCore
    @Bindable var settings: AppSettings

    var body: some View {
        let locale = settings.language.locale

        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebar(locale: locale)
                .frame(minWidth: 212)
                .navigationSplitViewColumnWidth(min: 212, ideal: 218, max: 248)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(
                    AppLocalization.string(navigation.selectedTab.localizationKey, locale: locale)
                )
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        Button {
                            navigation.goBack()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(!navigation.canGoBack)
                        .accessibilityLabel(Text("Back"))

                        Button {
                            navigation.goForward()
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(!navigation.canGoForward)
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(
            minWidth: KitSettingsWindowController.minWindowSize.width,
            maxWidth: KitSettingsWindowController.maxWindowSize.width,
            minHeight: KitSettingsWindowController.minWindowSize.height,
            maxHeight: KitSettingsWindowController.maxWindowSize.height
        )
        .environment(\.locale, locale)
    }

    // MARK: - Sidebar

    private func sidebar(locale: Locale) -> some View {
        let query = navigation.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchedTabs: [(tab: SettingsTab, subtitle: String?)] = SettingsTab.allCases.compactMap { tab in
            if query.isEmpty { return (tab, nil) }
            guard let subtitle = tab.matchedSubtitle(for: query, locale: locale) else { return nil }
            return (tab, subtitle.isEmpty ? nil : subtitle)
        }
        let primaryTabs = matchedTabs.filter { !$0.tab.isSecondaryGroup }
        let secondaryTabs = matchedTabs.filter { $0.tab.isSecondaryGroup }

        return VStack(spacing: 0) {
            // Search Settings field directly under the native sidebar toolbar inset
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(
                    AppLocalization.string("Search Settings", locale: locale),
                    text: $navigation.searchQuery
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                if !navigation.searchQuery.isEmpty {
                    Button(action: { navigation.searchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.065))
            )
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 12)

            if matchedTabs.isEmpty {
                VStack {
                    Text("No matching settings")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(primaryTabs, id: \.tab.id) { entry in
                            SidebarTabRow(
                                tab: entry.tab,
                                title: AppLocalization.string(entry.tab.localizationKey, locale: locale),
                                subtitle: entry.subtitle,
                                isSelected: navigation.selectedTab == entry.tab
                            ) {
                                navigation.select(entry.tab)
                            }
                        }

                        if !primaryTabs.isEmpty && !secondaryTabs.isEmpty {
                            Spacer().frame(height: 14)
                        }

                        ForEach(secondaryTabs, id: \.tab.id) { entry in
                            SidebarTabRow(
                                tab: entry.tab,
                                title: AppLocalization.string(entry.tab.localizationKey, locale: locale),
                                subtitle: entry.subtitle,
                                isSelected: navigation.selectedTab == entry.tab
                            ) {
                                navigation.select(entry.tab)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 14)
                }
            }
        }
    }

    // MARK: - Active Detail Page

    @ViewBuilder
    private var detailContent: some View {
        switch navigation.selectedTab {
        case .general:
            GeneralSettingsView(settings: settings, updateService: core.updateService)
        case .clipboard:
            ClipboardSettingsView(
                settings: settings,
                store: core.clipboardStore,
                systemClipboardHistory: core.systemClipboardHistory
            )
        case .interface:
            InterfaceSettingsView(settings: settings) {
                core.previewCopySound()
            }
        case .shortcuts:
            ShortcutsSettingsView()
        case .about:
            AboutSettingsView()
        }
    }
}

private struct SidebarTabRow: View {
    let tab: SettingsTab
    let title: String
    let subtitle: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tab.badgeColors.top, tab.badgeColors.bottom],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    Image(systemName: tab.symbolName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 22, height: 22)
                .shadow(color: .black.opacity(0.10), radius: 1, y: 0.5)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, subtitle == nil ? 5 : 4)
            .frame(minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.085) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private final class KitSettingsWindow: NSWindow {
    override var minSize: NSSize {
        get { KitSettingsWindowController.minWindowSize }
        set { super.minSize = KitSettingsWindowController.minWindowSize }
    }

    override var maxSize: NSSize {
        get { KitSettingsWindowController.maxWindowSize }
        set { super.maxSize = KitSettingsWindowController.maxWindowSize }
    }

    override var contentMinSize: NSSize {
        get { KitSettingsWindowController.minWindowSize }
        set { super.contentMinSize = KitSettingsWindowController.minWindowSize }
    }

    override var contentMaxSize: NSSize {
        get { KitSettingsWindowController.maxWindowSize }
        set { super.contentMaxSize = KitSettingsWindowController.maxWindowSize }
    }

    override func toggleFullScreen(_ sender: Any?) {}
    override func zoom(_ sender: Any?) {}
    override func performZoom(_ sender: Any?) {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Never intercept key equivalents while a shortcut recorder is actively capturing keys.
        if ShortcutRecorderControl.activeRecorder != nil {
            return false
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, event.keyCode == UInt16(kVK_ANSI_W) {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
