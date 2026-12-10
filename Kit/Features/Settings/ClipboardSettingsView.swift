import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum CardPasteGesture: Int, CaseIterable, Identifiable {
    case click
    case hold

    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .click: "Click"
        case .hold: "Hold"
        }
    }
}

struct ClipboardSettingsView: View {
    @Bindable var settings: AppSettings
    let store: ClipboardStore
    let systemClipboardHistory: SystemClipboardHistory
    private struct RetentionConfirmation: Identifiable {
        let id = UUID()
        let retention: ClipboardRetention
        let impact: ClipboardStore.RetentionImpact
    }
    @State private var retentionConfirmation: RetentionConfirmation?
    @State private var confirmingRetentionChange = false
    @State private var retentionChangeFailed = false
    @State private var clearHistoryImpact: ClipboardStore.RetentionImpact?
    @State private var confirmingClearHistory = false
    @State private var confirmingClearImageIndex = false
    @State private var confirmingRebuildImageIndex = false
    @State private var imageCountForRebuild = 0

    private var pasteGesture: Binding<CardPasteGesture> {
        Binding(
            get: { settings.holdToPaste ? .hold : .click },
            set: { settings.holdToPaste = ($0 == .hold) }
        )
    }

    var body: some View {
        PreferencesForm {
            Section("Behavior") {
                PreferencesRow(
                    label: "Card Paste Gesture",
                    description: "Choose how pointer clicks paste a card. Hold helps prevent accidental pastes. Keyboard shortcuts are unaffected."
                ) {
                    LiquidGlassSegmentedPicker(
                        options: CardPasteGesture.allCases,
                        selection: pasteGesture,
                        labelKey: { $0.title }
                    )
                }

                SettingsToggleRow(
                    title: "Move to Front After Pasting",
                    description: "Moves an item to the front of the list when pasted or copied from Kit. When off, items keep their original order.",
                    isOn: $settings.updateHistoryAfterAction
                )
            }

            Section("History") {
                PreferencesRow(
                    label: "Keep History For",
                    description: "Entries older than this are removed automatically. Shortening the period asks for confirmation first."
                ) {
                    Picker("Keep History For", selection: Binding(
                        get: { settings.clipboardRetention },
                        set: { changeRetention(to: $0) }
                    )) {
                        ForEach(ClipboardRetention.allCases) { retention in
                            Text(LocalizedStringKey(retention.title)).tag(retention)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }

                PreferencesRow(label: "Clear History") {
                    Button("Clear…") {
                        clearHistoryImpact = store.clearAllImpact()
                        confirmingClearHistory = true
                    }
                    .foregroundStyle(.red)
                }
            }

            Section("Image Text Search") {
                SettingsToggleRow(
                    title: "Recognize Text in Images",
                    description: "Extracts text from images locally on your Mac so you can find screenshots by searching their text.",
                    isOn: $settings.imageTextSearchEnabled
                )

                if settings.imageTextSearchEnabled || store.imageTextIndexState != .none {
                    PreferencesRow(label: "Image Text Index") {
                        switch store.imageTextIndexState {
                        case .indexed:
                            Button("Clear…") {
                                confirmingClearImageIndex = true
                            }
                            .foregroundStyle(.red)
                            .accessibilityLabel("Clear Index")
                        case .none:
                            Button("Rebuild Index…") {
                                imageCountForRebuild = store.imageTextIndexImageCount()
                                confirmingRebuildImageIndex = true
                            }
                        case .indexing:
                            Button("Indexing…") {}
                                .disabled(true)
                        }
                    }
                }
            }

            Section {
                if settings.clipboardDisabledApps.isEmpty {
                    Text("No ignored apps")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.clipboardDisabledApps, id: \.self) { bundleID in
                        DisabledAppRow(bundleID: bundleID) {
                            settings.clipboardDisabledApps.removeAll { $0 == bundleID }
                        }
                    }
                }

                Button(action: addExcludedApp) {
                    Label("Add Application…", systemImage: "plus")
                }
                .buttonStyle(.borderless)
            } header: {
                Text("Ignored Apps")
            } footer: {
                Text("Anything copied from these apps won’t be saved to Kit. Password managers are excluded by default.")
            }

            Section {
                SettingsToggleRow(
                    title: "Disable Spotlight Clipboard History",
                    isOn: Binding(
                        get: { systemClipboardHistory.isDisabled },
                        set: { systemClipboardHistory.setDisabled($0) }
                    )
                )
            } header: {
                Text("System Integration")
            } footer: {
                Text("Turns off macOS Spotlight’s built-in clipboard history so it doesn’t duplicate Kit. Standard copy and paste continue to work normally.")
            }
        }
        .onAppear {
            systemClipboardHistory.refresh()
        }
        .task {
            for await _ in NotificationCenter.default.notifications(
                named: NSApplication.didBecomeActiveNotification
            ) {
                systemClipboardHistory.refresh()
            }
        }
        .confirmationDialog(
            Text(verbatim: retentionConfirmationTitle),
            isPresented: $confirmingRetentionChange,
            titleVisibility: .visible,
            presenting: retentionConfirmation
        ) { confirmation in
            Button("Delete and Change", role: .destructive) {
                changeRetention(to: confirmation.retention, confirming: confirmation.impact)
            }
            Button("Cancel", role: .cancel) { retentionConfirmation = nil }
        } message: { confirmation in
            Text(verbatim: retentionConfirmationMessage(confirmation.impact))
        }
        .task(id: retentionConfirmation?.id) {
            guard retentionConfirmation != nil else { return }
            // Let the previous native sheet dismiss before presenting revised counts.
            await Task.yield()
            guard !Task.isCancelled else { return }
            confirmingRetentionChange = true
        }
        .alert("Couldn't change history retention", isPresented: $retentionChangeFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("History and the retention setting haven't changed, try again")
        }
        .confirmationDialog(
            "Clear clipboard history?",
            isPresented: $confirmingClearHistory,
            titleVisibility: .visible
        ) {
            Button("Clear History", role: .destructive) {
                store.clearAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let impact = clearHistoryImpact, impact.itemCount > 0 {
                Text(verbatim: retentionConfirmationMessage(impact))
            } else {
                Text("This can't be undone")
            }
        }
        .confirmationDialog(
            "Clear the image text index?",
            isPresented: $confirmingClearImageIndex,
            titleVisibility: .visible
        ) {
            Button("Clear Index", role: .destructive) {
                if !store.clearImageTextIndex() { NSSound.beep() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Images stay in your history, but you won't be able to find them by their text")
        }
        .confirmationDialog(
            "Rebuild the image text index?",
            isPresented: $confirmingRebuildImageIndex,
            titleVisibility: .visible
        ) {
            Button("Rebuild") {
                if !store.rebuildImageTextIndex() { NSSound.beep() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: String(
                format: AppLocalization.string(
                    "Kit will re-read text from %d images in your history, this uses significant CPU",
                    locale: settings.language.locale),
                locale: settings.language.locale,
                imageCountForRebuild))
        }
    }

    private func addExcludedApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.application]
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = AppLocalization.string("Add", locale: settings.language.locale)
        guard panel.runModal() == .OK else { return }

        var apps = settings.clipboardDisabledApps
        for url in panel.urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier,
                !apps.contains(bundleID)
            else { continue }
            apps.append(bundleID)
        }
        settings.clipboardDisabledApps = apps
    }

    private func changeRetention(
        to retention: ClipboardRetention, confirming impact: ClipboardStore.RetentionImpact? = nil
    ) {
        guard retention != settings.clipboardRetention else { return }
        switch settings.changeClipboardRetention(to: retention, in: store, confirming: impact) {
        case .applied:
            retentionConfirmation = nil
        case .confirmationRequired(let currentImpact):
            retentionConfirmation = RetentionConfirmation(retention: retention, impact: currentImpact)
        case .failed:
            retentionConfirmation = nil
            retentionChangeFailed = true
        }
    }

    private var retentionConfirmationTitle: String {
        guard let confirmation = retentionConfirmation else { return "" }
        let locale = settings.language.locale
        return String(
            format: AppLocalization.string("Change history retention to %@?", locale: locale),
            locale: locale,
            AppLocalization.string(confirmation.retention.title, locale: locale))
    }

    private func retentionConfirmationMessage(_ impact: ClipboardStore.RetentionImpact) -> String {
        let locale = settings.language.locale
        return String(
            format: AppLocalization.string(
                "Permanently delete %@ history entries\nIncluding %@ images and %@ entries in Stacks\n\nThis can't be undone",
                locale: locale),
            locale: locale,
            impact.itemCount.formatted(.number.locale(locale)),
            impact.imageCount.formatted(.number.locale(locale)),
            impact.stackItemCount.formatted(.number.locale(locale)))
    }
}

private struct DisabledAppRow: View {
    let bundleID: String
    let onRemove: () -> Void

    private var appURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    private var displayName: String {
        guard let url = appURL else { return bundleID }
        if let bundle = Bundle(url: url) {
            let localized = bundle.localizedInfoDictionary
            let info = bundle.infoDictionary
            if let name = localized?["CFBundleDisplayName"] as? String ?? info?[
                "CFBundleDisplayName"]
                as? String
            {
                return name
            }
            if let name = localized?["CFBundleName"] as? String ?? info?["CFBundleName"] as? String
            {
                return name
            }
        }
        return FileManager.default.displayName(atPath: url.path)
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.lg) {
            Image(nsImage: appURL.map { IconCache.icon(forFile: $0.path) } ?? genericIcon)
                .resizable()
                .frame(width: 22, height: 22)
            Text(displayName)
                .font(.body)
                .lineLimit(1)
            Spacer(minLength: Theme.Spacing.xl)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
    }

    private var genericIcon: NSImage {
        NSWorkspace.shared.icon(for: .applicationBundle)
    }
}
