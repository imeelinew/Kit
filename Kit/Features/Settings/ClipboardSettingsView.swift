import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
    @State private var confirmingRebuildImageIndex = false
    @State private var imageCountForRebuild = 0

    var body: some View {
        SettingsPageScroll {
            SettingsCardSection("System Clipboard") {
                SettingsToggleRow(
                    label: "Disable System Clipboard",
                    isOn: Binding(
                        get: { systemClipboardHistory.isDisabled },
                        set: { systemClipboardHistory.setDisabled($0) }
                    )
                )
            }

            SettingsCardSection("Disabled Applications") {
                ForEach(Array(settings.clipboardDisabledApps.enumerated()), id: \.element) { index, bundleID in
                    if index > 0 { SettingsCardDivider() }
                    DisabledAppRow(bundleID: bundleID) {
                        settings.clipboardDisabledApps.removeAll { $0 == bundleID }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(minHeight: 40)
                }

                if !settings.clipboardDisabledApps.isEmpty {
                    SettingsCardDivider()
                }

                HStack {
                    Button(action: addExcludedApp) {
                        Label("Add Application…", systemImage: "plus")
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(minHeight: 38)
            }

            SettingsCardSection("Clipboard History") {
                SettingsToggleRow(
                    label: "Update history after action",
                    isOn: $settings.updateHistoryAfterAction
                )
                SettingsCardDivider()
                SettingsRow(label: "Keep history for") {
                    Picker("Keep history for", selection: Binding(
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
                }
                SettingsCardDivider()
                SettingsRow(label: "Clear history") {
                    Button("Clear…", action: clearHistory)
                        .foregroundStyle(.red)
                        .controlSize(.regular)
                }
            }

            SettingsCardSection("Image Text Recognition") {
                SettingsToggleRow(
                    label: "Search Text in Images",
                    isOn: $settings.imageTextSearchEnabled
                )
                SettingsCardDivider()
                SettingsRow(label: "Image Text Index") {
                    switch store.imageTextIndexState {
                    case .indexed:
                        Button("Clear…", action: clearImageTextIndex)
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
        .alert("Couldn't change history retention", isPresented: $retentionChangeFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("History and the retention setting haven't changed, try again")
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

    private func clearHistory() {
        guard confirmClear(
            title: "Clear clipboard history?",
            message: "This can't be undone",
            buttonTitle: "Clear History"
        ) else { return }
        store.clearAll()
    }

    private func clearImageTextIndex() {
        guard confirmClear(
            title: "Clear the image text index?",
            message: "Images stay in your history, but you won't be able to find them by their text",
            buttonTitle: "Clear Index"
        ) else { return }
        if !store.clearImageTextIndex() { NSSound.beep() }
    }

    private func confirmClear(title: String, message: String, buttonTitle: String) -> Bool {
        let locale = settings.language.locale
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AppLocalization.string(title, locale: locale)
        alert.informativeText = AppLocalization.string(message, locale: locale)
        alert.addButton(withTitle: AppLocalization.string(buttonTitle, locale: locale))
        alert.addButton(withTitle: AppLocalization.string("Cancel", locale: locale))
        alert.buttons.first?.hasDestructiveAction = true
        return alert.runModal() == .alertFirstButtonReturn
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
