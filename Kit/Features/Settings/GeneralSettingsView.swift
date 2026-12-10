import AppKit
import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var settings: AppSettings
    @Bindable var updateService: UpdateService
    @Environment(\.locale) private var locale
    @State private var showUpdateOptionsSheet = false
    @State private var statusNow = Date()

    var body: some View {
        PreferencesForm {
            Section {
                VStack(spacing: 0) {
                    // Row 1: App icon with Rex-style gradient green badge + status + capsule Check Now button
                    HStack(spacing: 10) {
                        ZStack(alignment: .bottomTrailing) {
                            Image(nsImage: NSApp.applicationIconImage)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 40, height: 40)

                            ZStack {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                Color(red: 0.56, green: 0.89, blue: 0.30),
                                                Color(red: 0.09, green: 0.65, blue: 0.05),
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                Image(systemName: "checkmark.circle")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .frame(width: 17.5, height: 17.5)
                            .shadow(color: .black.opacity(0.26), radius: 2, y: 1)
                            .offset(x: -1.5, y: -3.0)
                        }

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("Kit is up to date")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(lastCheckedSubtitle)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 10)

                        Button("Check Now") {
                            updateService.checkForUpdates()
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.regular)
                        .disabled(!updateService.canCheckForUpdates)
                    }
                    .padding(.top, -2)
                    .padding(.bottom, 8)

                    Divider()

                    // Row 2: Update Channel (Stable) + (i) preferences sheet trigger
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("Update Channel")
                                .font(.system(size: 13))
                                .foregroundStyle(.primary)
                            Text(LocalizedStringKey(updateService.channel.summary))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 10)

                        Picker("Update Channel", selection: $updateService.channel) {
                            ForEach(UpdateChannel.allCases) { channel in
                                Text(LocalizedStringKey(channel.title)).tag(channel)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .fixedSize()

                        Button(action: { showUpdateOptionsSheet = true }) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 15, weight: .regular))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Update Options"))
                    }
                    .padding(.top, 8)
                    .padding(.bottom, -2)
                }
            }

            Section("Startup") {
                Toggle("Launch at Login", isOn: $settings.launchAtLogin)
            }

            Section("Language") {
                Picker("App Language", selection: $settings.language) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(LocalizedStringKey(language.title)).tag(language)
                    }
                }
                .pickerStyle(.menu)
            }
        }
        .onAppear {
            settings.launchAtLogin = LaunchAtLogin.isEnabled
            updateService.refreshStatus()
            statusNow = Date()
        }
        .sheet(isPresented: $showUpdateOptionsSheet) {
            UpdateOptionsSheet(updateService: updateService, locale: locale)
                .environment(\.locale, locale)
        }
    }

    private var lastCheckedSubtitle: String {
        guard let date = updateService.lastUpdateCheckDate else {
            return AppLocalization.string("Never checked", locale: locale)
        }
        let elapsed = max(0, statusNow.timeIntervalSince(date))
        if elapsed < 60 {
            return AppLocalization.string("Last checked just now", locale: locale)
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        let relative = formatter.localizedString(for: date, relativeTo: statusNow)
        return String(
            format: AppLocalization.string("Last checked %@", locale: locale),
            locale: locale,
            relative)
    }
}

private struct UpdateOptionsSheet: View {
    @Bindable var updateService: UpdateService
    let locale: Locale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Automatically check for updates")
                            .font(.system(size: 13))
                            .foregroundStyle(.primary)
                        Text("Checks for new Kit releases in the background.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Toggle(
                        "Automatically check for updates",
                        isOn: Binding(
                            get: { updateService.automaticallyChecksForUpdates },
                            set: { updateService.setAutomaticallyChecksForUpdates($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.5)
                    .padding(.horizontal, 14)

                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Download new updates when available")
                            .font(.system(size: 13))
                            .foregroundStyle(.primary)
                        Text("Downloads updates in the background and prompts to install.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Toggle(
                        "Download new updates when available",
                        isOn: Binding(
                            get: { updateService.automaticallyDownloadsUpdates },
                            set: { updateService.setAutomaticallyDownloadsUpdates($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(!updateService.automaticallyChecksForUpdates)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .opacity(updateService.automaticallyChecksForUpdates ? 1 : 0.5)
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.032))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055),
                        lineWidth: 0.5)
            )
            .padding(18)

            Divider()

            HStack {
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 436)
    }
}

struct AppearanceSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        PreferencesForm {
            Section("Color Scheme") {
                HStack(spacing: 16) {
                    ForEach(AppAppearance.allCases) { option in
                        AppearanceSchemeCard(
                            appearance: option,
                            isSelected: settings.appearance == option
                        ) {
                            settings.appearance = option
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Menu Bar") {
                Toggle("Show Menu Bar Icon", isOn: $settings.showMenuBarIcon)
                Toggle("Icon Animation", isOn: $settings.animateMenuBarIconOnCopy)
                    .disabled(!settings.showMenuBarIcon)
            }

            Section("Content Preview") {
                Toggle("Render Markdown", isOn: $settings.renderMarkdown)
            }

            Section("Pinned Cards") {
                PreferencesRow(label: "Pinned Image Size") {
                    LiquidGlassSegmentedPicker(
                        options: PinnedImageSize.allCases,
                        selection: $settings.pinnedImageSize,
                        label: { LocalizedStringKey($0.title) }
                    )
                }
            }
        }
    }
}

struct SoundSettingsView: View {
    @Bindable var settings: AppSettings
    let onPreviewSound: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        PreferencesForm {
            Section("Sound Effects") {
                Toggle("Enable Sound Effects", isOn: $settings.soundEffectsEnabled)

                Picker("Sound Effect", selection: $settings.copySoundEffect) {
                    ForEach(CopySoundEffect.allCases) { option in
                        Text(option.title(locale: locale)).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .disabled(!settings.soundEffectsEnabled)
            }
        }
        .onChange(of: settings.copySoundEffect) {
            onPreviewSound()
        }
    }
}

struct AboutSettingsView: View {
    @Environment(\.locale) private var locale
    private static let repositoryURL = URL(string: "https://github.com/imeelinew/Kit")!
    private static let acknowledgments: [(name: String, url: URL)] = [
        ("Raycast", URL(string: "https://www.raycast.com")!),
        ("TinyCast", URL(string: "https://github.com/abue-ammar/tinycast")!),
        ("Sparkle", URL(string: "https://github.com/sparkle-project/Sparkle")!),
        ("swift-cmark", URL(string: "https://github.com/apple/swift-cmark")!),
        ("swift-markdown", URL(string: "https://github.com/apple/swift-markdown")!),
    ]

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Kit"
    }

    private var versionString: String {
        let short =
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(short) (\(build))"
    }

    var body: some View {
        PreferencesForm {
            Section {
                HStack(alignment: .center, spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 56, height: 56)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(appName)
                            .font(.title2.weight(.semibold))
                        Text(
                            "\(AppLocalization.string("Version", locale: locale)) \(versionString)"
                        )
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)
                }
            }

            Section("Repository") {
                HStack {
                    Text("GitHub")
                    Spacer()
                    Link(destination: Self.repositoryURL) {
                        HStack(spacing: 4) {
                            Text("imeelinew/Kit")
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                }
            }

            Section("Acknowledgments") {
                ForEach(Self.acknowledgments, id: \.name) { item in
                    HStack {
                        Text(item.name)
                        Spacer()
                        Link(destination: item.url) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}
