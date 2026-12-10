import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts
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
final class KitSettingsWindowController {
    private unowned let core: AppCore
    private let activationPolicy: ActivationPolicyCoordinator
    private let navigation = SettingsNavigationModel()
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?
    private var commandWCloseView: CommandWCloseView?

    init(core: AppCore, activationPolicy: ActivationPolicyCoordinator) {
        self.core = core
        self.activationPolicy = activationPolicy
    }

    var isVisible: Bool { window?.isVisible == true }

    func show(tab: SettingsTab = .general) {
        if window == nil { makeWindow() }
        navigation.select(tab, recordHistory: false)
        navigation.searchQuery = ""
        guard let window else { return }
        activationPolicy.acquire("settings")
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func focus() {
        guard let window else { return }
        activationPolicy.acquire("settings")
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() {
        let initialSize = NSSize(width: 740, height: 540)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 660, height: 440)
        window.collectionBehavior = [.fullScreenNone, .fullScreenDisallowsTiling]
        window.isReleasedWhenClosed = false
        window.backgroundColor = .windowBackgroundColor

        let root = KitSettingsRootView(
            navigation: navigation,
            core: core,
            settings: core.settings
        )
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: initialSize)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting

        if !window.setFrameUsingName("KitSettingsWindow") {
            window.center()
        }
        window.setFrameAutosaveName("KitSettingsWindow")

        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.activationPolicy.release("settings")
            }
        }
        installCommandWCloseView(on: window)
        self.window = window
    }

    private func installCommandWCloseView(on window: NSWindow) {
        guard let content = window.contentView else { return }
        let view = CommandWCloseView(frame: content.bounds)
        view.autoresizingMask = [.width, .height]
        content.addSubview(view)
        commandWCloseView = view
    }
}

// MARK: - Two-Column macOS System Settings Shell

private struct KitSettingsRootView: View {
    @Bindable var navigation: SettingsNavigationModel
    let core: AppCore
    @Bindable var settings: AppSettings

    var body: some View {
        let locale = settings.language.locale

        return HStack(spacing: 0) {
            sidebar(locale: locale)
                .frame(width: 216)

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 0.5)
                .ignoresSafeArea()

            detailPane(locale: locale)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .ignoresSafeArea(.all, edges: .top)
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
            // Clearance for native window traffic lights
            Spacer().frame(height: 46)

            // Search Settings input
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
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.065))
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 12)

            if matchedTabs.isEmpty {
                VStack(spacing: 6) {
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
        .background(SettingsSidebarBackdrop())
    }

    // MARK: - Detail Pane

    private func detailPane(locale: Locale) -> some View {
        VStack(spacing: 0) {
            // Top bar: Back/Forward glass pill + Bold page title
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    Button(action: { navigation.goBack() }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(navigation.canGoBack ? Color.primary : Color.primary.opacity(0.28))
                            .frame(width: 30, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!navigation.canGoBack)

                    Rectangle()
                        .fill(Color.primary.opacity(0.12))
                        .frame(width: 0.5, height: 15)

                    Button(action: { navigation.goForward() }) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(navigation.canGoForward ? Color.primary : Color.primary.opacity(0.28))
                            .frame(width: 30, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!navigation.canGoForward)
                }
                .padding(.horizontal, 2)
                .frame(height: 30)
                .glassEffect(.regular, in: Capsule())

                Text(AppLocalization.string(navigation.selectedTab.localizationKey, locale: locale))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)

                Spacer()
            }
            .padding(.horizontal, 24)
            .frame(height: 56)

            // Active page content
            Group {
                switch navigation.selectedTab {
                case .general:
                    GeneralSettingsView(settings: settings, updateService: core.updateService)
                case .appearance:
                    AppearanceSettingsView(settings: settings)
                case .clipboard:
                    ClipboardSettingsView(
                        settings: settings,
                        store: core.clipboardStore,
                        systemClipboardHistory: core.systemClipboardHistory
                    )
                case .sound:
                    SoundSettingsView(settings: settings) {
                        core.previewCopySound()
                    }
                case .shortcuts:
                    ShortcutsSettingsView()
                case .about:
                    AboutSettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct SidebarTabRow: View {
    let tab: SettingsTab
    let title: String
    let subtitle: String?
    let isSelected: Bool
    let action: () -> Void
    @State private var hovered = false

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
                    .fill(
                        isSelected
                            ? Color.primary.opacity(0.085)
                            : (hovered ? Color.primary.opacity(0.04) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private final class CommandWCloseView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers == .command, event.keyCode == UInt16(kVK_ANSI_W) else {
            return super.performKeyEquivalent(with: event)
        }
        var responder: NSResponder? = window?.firstResponder
        while let current = responder {
            if current is KeyboardShortcuts.RecorderCocoa
                || current is LocalShortcutRecorderCocoa
            { return false }
            responder = current.nextResponder
        }
        window?.performClose(nil)
        return true
    }
}
