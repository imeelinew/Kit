import AppKit
import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var settings: AppSettings
    let updateService: UpdateService

    var body: some View {
        PreferencesForm {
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

            Section("Updates") {
                Toggle(
                    "Automatically Check for Updates",
                    isOn: Binding(
                        get: { updateService.automaticallyChecksForUpdates },
                        set: { updateService.setAutomaticallyChecksForUpdates($0) }
                    )
                )
            }
        }
        .onAppear {
            settings.launchAtLogin = LaunchAtLogin.isEnabled
        }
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
                    Picker("Pinned Image Size", selection: $settings.pinnedImageSize) {
                        ForEach(PinnedImageSize.allCases) { option in
                            Text(LocalizedStringKey(option.title)).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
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

                Toggle("Universal Clipboard Sound", isOn: $settings.universalClipboardSoundEnabled)
                    .disabled(!settings.soundEffectsEnabled)

                Picker("Sound Effect", selection: $settings.copySoundEffect) {
                    ForEach(CopySoundEffect.allCases) { option in
                        Text(option.title(locale: locale)).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .disabled(!settings.soundEffectsEnabled)
            }

            Section("Haptics") {
                Toggle("Haptic Feedback", isOn: $settings.hapticFeedbackEnabled)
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
        ("KeyboardShortcuts", URL(string: "https://github.com/sindresorhus/KeyboardShortcuts")!),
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
