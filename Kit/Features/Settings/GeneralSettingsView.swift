import AppKit
import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var settings: AppSettings
    let updateService: UpdateService

    var body: some View {
        SettingsPageScroll {
            SettingsCardSection("Startup") {
                SettingsToggleRow(label: "Launch at Login", isOn: $settings.launchAtLogin)
            }

            SettingsCardSection("Language") {
                SettingsRow(label: "App Language") {
                    Picker("App Language", selection: $settings.language) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(LocalizedStringKey(language.title)).tag(language)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            SettingsCardSection("Updates") {
                SettingsToggleRow(
                    label: "Automatically Check for Updates",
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
        SettingsPageScroll {
            SettingsCardSection("Appearance") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Color Scheme")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 14) {
                        ForEach(AppAppearance.allCases) { option in
                            AppearanceSchemeCard(
                                appearance: option,
                                isSelected: settings.appearance == option
                            ) {
                                settings.appearance = option
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            SettingsCardSection("Menu Bar") {
                SettingsToggleRow(label: "Show Menu Bar Icon", isOn: $settings.showMenuBarIcon)
                SettingsCardDivider()
                SettingsToggleRow(
                    label: "Icon Animation",
                    isOn: $settings.animateMenuBarIconOnCopy,
                    disabled: !settings.showMenuBarIcon
                )
            }

            SettingsCardSection("Content Preview") {
                SettingsToggleRow(label: "Render Markdown", isOn: $settings.renderMarkdown)
            }

            SettingsCardSection("Pinned Cards") {
                SettingsRow(label: "Pinned Image Size") {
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
        SettingsPageScroll {
            SettingsCardSection("Sound Effects") {
                SettingsToggleRow(label: "Enable Sound Effects", isOn: $settings.soundEffectsEnabled)
                SettingsCardDivider()
                SettingsToggleRow(
                    label: "Universal Clipboard Sound",
                    isOn: $settings.universalClipboardSoundEnabled,
                    disabled: !settings.soundEffectsEnabled
                )
                SettingsCardDivider()
                SettingsRow(label: "Sound Effect") {
                    Picker("Sound Effect", selection: $settings.copySoundEffect) {
                        ForEach(CopySoundEffect.allCases) { option in
                            Text(option.title(locale: locale)).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!settings.soundEffectsEnabled)
                    .accessibilityLabel("Sound Effect")
                }
                .opacity(settings.soundEffectsEnabled ? 1 : 0.5)
            }

            SettingsCardSection("Haptics") {
                SettingsToggleRow(label: "Haptic Feedback", isOn: $settings.hapticFeedbackEnabled)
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
        SettingsPageScroll {
            SettingsCardSection {
                HStack(alignment: .center, spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 56, height: 56)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(appName)
                            .font(.system(size: 18, weight: .semibold))
                        Text(
                            "\(AppLocalization.string("Version", locale: locale)) \(versionString)"
                        )
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            }

            SettingsCardSection("Repository") {
                SettingsRow(label: "Repository") {
                    Button("GitHub Repository") {
                        NSWorkspace.shared.open(Self.repositoryURL)
                    }
                    .controlSize(.regular)
                }
            }

            SettingsCardSection("Acknowledgments") {
                ForEach(Array(Self.acknowledgments.enumerated()), id: \.element.name) { index, item in
                    if index > 0 { SettingsCardDivider() }
                    HStack {
                        Text(item.name)
                            .font(.system(size: 13))
                        Spacer()
                        Link(destination: item.url) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: 38)
                }
            }
        }
    }
}
