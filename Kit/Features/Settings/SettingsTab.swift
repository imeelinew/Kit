import SwiftUI

enum SettingsTab: Int, CaseIterable, Hashable, Identifiable {
    case general, appearance, clipboard, sound, shortcuts, about

    var id: Int { rawValue }

    var localizationKey: String {
        switch self {
        case .general: return "General"
        case .shortcuts: return "Shortcuts"
        case .appearance: return "Appearance"
        case .sound: return "Sound"
        case .clipboard: return "Clipboard"
        case .about: return "About"
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape.fill"
        case .appearance: return "paintbrush.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        case .sound: return "speaker.wave.2.fill"
        case .shortcuts: return "command"
        case .about: return "info.circle.fill"
        }
    }

    /// System Settings style rounded-square badge color for each sidebar item.
    var badgeColors: (top: Color, bottom: Color) {
        switch self {
        case .general:
            return (Color(red: 0.60, green: 0.60, blue: 0.64), Color(red: 0.48, green: 0.48, blue: 0.52))
        case .appearance:
            return (Color(red: 0.16, green: 0.56, blue: 1.00), Color(red: 0.04, green: 0.42, blue: 0.96))
        case .clipboard:
            return (Color(red: 1.00, green: 0.62, blue: 0.12), Color(red: 0.96, green: 0.48, blue: 0.04))
        case .sound:
            return (Color(red: 1.00, green: 0.30, blue: 0.36), Color(red: 0.92, green: 0.16, blue: 0.28))
        case .shortcuts:
            return (Color(red: 0.44, green: 0.42, blue: 0.92), Color(red: 0.34, green: 0.32, blue: 0.84))
        case .about:
            return (Color(red: 0.24, green: 0.72, blue: 0.92), Color(red: 0.10, green: 0.58, blue: 0.84))
        }
    }

    /// Visual sidebar grouping (core settings vs informational tab).
    var isSecondaryGroup: Bool {
        self == .about
    }

    /// Real setting labels inside this tab used by the live sidebar search bar.
    var searchableKeys: [String] {
        switch self {
        case .general:
            return [
                "General", "Updates", "Update Channel", "Check Now",
                "Automatically check for updates", "Download new updates when available",
                "Startup", "Launch at Login",
                "Language", "App Language",
            ]
        case .appearance:
            return [
                "Appearance", "Color Scheme", "Follow System", "Light", "Dark",
                "Menu Bar", "Show Menu Bar Icon", "Icon Animation",
                "Content Preview", "Render Markdown",
                "Pinned Cards", "Pinned Image Size",
            ]
        case .clipboard:
            return [
                "Clipboard", "System Clipboard", "Disable System Clipboard",
                "Disabled Applications", "Add Application…",
                "Clipboard History", "Hold to Paste", "Update history after action", "Keep history for", "Clear history",
                "Image Text Recognition", "Search Text in Images", "Image Text Index",
            ]
        case .sound:
            return [
                "Sound", "Sound Effects", "Enable Sound Effects", "Sound Effect",
            ]
        case .shortcuts:
            return [
                "Shortcuts", "Activation", "Show Kit",
                "Palette", "Search", "Previous Stack", "Next Stack",
                "Show Next Type", "Show Previous Type",
                "Actions", "Quick Look", "Copy to Clipboard", "Pin to Screen",
                "Show in Finder", "Toggle Favorites", "Delete Entry",
            ]
        case .about:
            return [
                "About", "Repository", "GitHub Repository", "Acknowledgments",
            ]
        }
    }

    /// Returns the first matching localized setting subtitle for a non-empty search query, or nil if no match.
    func matchedSubtitle(for query: String, locale: Locale) -> String? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        let tabTitle = AppLocalization.string(localizationKey, locale: locale)
        if tabTitle.localizedCaseInsensitiveContains(needle)
            || localizationKey.localizedCaseInsensitiveContains(needle)
        {
            return ""
        }
        for key in searchableKeys {
            let localized = AppLocalization.string(key, locale: locale)
            if localized.localizedCaseInsensitiveContains(needle)
                || key.localizedCaseInsensitiveContains(needle)
            {
                return localized
            }
        }
        return nil
    }
}
