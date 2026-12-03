import AppKit
import Observation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english
    case simplifiedChinese

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Follow System"
        case .english: return "English"
        case .simplifiedChinese: return "Simplified Chinese"
        }
    }

    var locale: Locale {
        switch self {
        case .system: return .autoupdatingCurrent
        case .english: return Locale(identifier: "en")
        case .simplifiedChinese: return Locale(identifier: "zh-Hans")
        }
    }
}

/// AppKit strings must use the selected language's .lproj bundle explicitly.
/// `String(localized:locale:)` only uses its locale for formatting interpolated values.
enum AppLocalization {
    static func string(_ key: String, locale: Locale) -> String {
        let language: String?
        switch locale.identifier {
        case "en": language = "en"
        case "zh-Hans": language = "zh-Hans"
        default: language = nil
        }
        let bundle = language.flatMap { code in
            Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:))
        } ?? .main
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}

extension ClipboardStack {
    func displayName(locale: Locale) -> String {
        isFavorites ? AppLocalization.string("Favorites", locale: locale) : name
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Follow System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    @MainActor
    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

enum PinnedImageSize: String, CaseIterable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    var longestEdge: CGFloat {
        switch self {
        case .small: return 360
        case .medium: return 480
        case .large: return 640
        }
    }
}

enum CopySoundEffect: Int, CaseIterable, Identifiable {
    // Declaration order is the order shown in Settings. Raw values keep the two
    // surviving legacy sounds on their original numbers so existing selections
    // still play the same sound.
    case woodTap = 5
    case doubleTap = 6
    case crispPing = 1
    case lowKnock = 3

    var id: Int { rawValue }

    func title(locale: Locale) -> String {
        switch self {
        case .woodTap: return AppLocalization.string("Wood Tap", locale: locale)
        case .doubleTap: return AppLocalization.string("Double Tap", locale: locale)
        case .crispPing: return AppLocalization.string("Crisp Ping", locale: locale)
        case .lowKnock: return AppLocalization.string("Low Knock", locale: locale)
        }
    }

    var resourceName: String {
        switch self {
        case .woodTap: return "copy-sound-wood-tap"
        case .doubleTap: return "copy-sound-double-tap"
        case .crispPing: return "copy-sound-crisp-ping"
        case .lowKnock: return "copy-sound-low-knock"
        }
    }
}

@MainActor
@Observable
final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var reconcilingLaunchAtLogin = false
    @ObservationIgnored private var imageTextSearchObservers: [UUID: (Bool) -> Void] = [:]
    @ObservationIgnored private var updateHistoryAfterActionObservers: [UUID: (Bool) -> Void] = [:]
    @ObservationIgnored private var languageObservers: [UUID: (AppLanguage) -> Void] = [:]
    @ObservationIgnored private var showMenuBarIconObservers: [UUID: (Bool) -> Void] = [:]

    private enum Key {
        static let clipboardRetention = "clipboardRetentionDays"
        static let updateHistoryAfterAction = "updateHistoryAfterAction"
        static let clipboardDisabledApps = "clipboardDisabledApps"
        static let clipboardPaused = "clipboardPaused"
        static let clipboardPauseUntil = "clipboardPauseUntil"
        static let launchAtLogin = "launchAtLogin"
        static let renderMarkdown = "renderMarkdown"
        static let imageTextSearchEnabled = "imageTextSearchEnabled"
        static let language = "appLanguage"
        static let appearance = "appAppearance"
        static let pinnedImageSize = "pinnedImageSize"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let animateMenuBarIconOnCopy = "animateMenuBarIconOnCopy"
        static let soundEffectsEnabled = "soundEffectsEnabled"
        static let universalClipboardSoundEnabled = "universalClipboardSoundEnabled"
        static let copySoundEffect = "copySoundEffect"
        static let hapticFeedbackEnabled = "hapticFeedbackEnabled"
    }

    private(set) var clipboardRetention: ClipboardRetention {
        didSet { defaults.set(clipboardRetention.rawValue, forKey: Key.clipboardRetention) }
    }

    var updateHistoryAfterAction: Bool {
        didSet {
            defaults.set(updateHistoryAfterAction, forKey: Key.updateHistoryAfterAction)
            for observer in updateHistoryAfterActionObservers.values {
                observer(updateHistoryAfterAction)
            }
        }
    }

    /// Persist only a committed policy; requests and cancelled confirmations never reach defaults.
    func changeClipboardRetention(
        to retention: ClipboardRetention, in store: ClipboardStore,
        confirming impact: ClipboardStore.RetentionImpact? = nil, at date: Date = Date()
    ) -> ClipboardStore.RetentionChangeResult {
        let result = store.changeRetention(to: retention, confirming: impact, at: date)
        if result == .applied { clipboardRetention = retention }
        return result
    }

    var clipboardDisabledApps: [String] {
        didSet { defaults.set(clipboardDisabledApps, forKey: Key.clipboardDisabledApps) }
    }

    var launchAtLogin: Bool {
        didSet {
            guard !reconcilingLaunchAtLogin else { return }
            let actual = LaunchAtLogin.set(launchAtLogin)
            defaults.set(actual, forKey: Key.launchAtLogin)
            guard actual != launchAtLogin else { return }
            reconcilingLaunchAtLogin = true
            launchAtLogin = actual
            reconcilingLaunchAtLogin = false
        }
    }

    var renderMarkdown: Bool {
        didSet { defaults.set(renderMarkdown, forKey: Key.renderMarkdown) }
    }

    var imageTextSearchEnabled: Bool {
        didSet {
            defaults.set(imageTextSearchEnabled, forKey: Key.imageTextSearchEnabled)
            for observer in imageTextSearchObservers.values {
                observer(imageTextSearchEnabled)
            }
        }
    }

    var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Key.language)
            for observer in languageObservers.values {
                observer(language)
            }
        }
    }

    var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Key.appearance)
            appearance.apply()
        }
    }

    var pinnedImageSize: PinnedImageSize {
        didSet { defaults.set(pinnedImageSize.rawValue, forKey: Key.pinnedImageSize) }
    }

    var showMenuBarIcon: Bool {
        didSet {
            defaults.set(showMenuBarIcon, forKey: Key.showMenuBarIcon)
            for observer in showMenuBarIconObservers.values {
                observer(showMenuBarIcon)
            }
        }
    }

    var animateMenuBarIconOnCopy: Bool {
        didSet { defaults.set(animateMenuBarIconOnCopy, forKey: Key.animateMenuBarIconOnCopy) }
    }

    var soundEffectsEnabled: Bool {
        didSet { defaults.set(soundEffectsEnabled, forKey: Key.soundEffectsEnabled) }
    }

    var universalClipboardSoundEnabled: Bool {
        didSet { defaults.set(universalClipboardSoundEnabled, forKey: Key.universalClipboardSoundEnabled) }
    }

    var copySoundEffect: CopySoundEffect {
        didSet { defaults.set(copySoundEffect.rawValue, forKey: Key.copySoundEffect) }
    }

    /// Trackpad ticks when the pointer crosses a list row or a row crosses the viewport edge.
    var hapticFeedbackEnabled: Bool {
        didSet { defaults.set(hapticFeedbackEnabled, forKey: Key.hapticFeedbackEnabled) }
    }

    func observeImageTextSearchEnabled(
        initial: Bool = true, _ handler: @escaping (Bool) -> Void
    ) -> ObservationToken {
        let id = UUID()
        imageTextSearchObservers[id] = handler
        if initial { handler(imageTextSearchEnabled) }
        return ObservationToken { [weak self] in
            self?.imageTextSearchObservers.removeValue(forKey: id)
        }
    }

    func observeUpdateHistoryAfterAction(
        initial: Bool = true, _ handler: @escaping (Bool) -> Void
    ) -> ObservationToken {
        let id = UUID()
        updateHistoryAfterActionObservers[id] = handler
        if initial { handler(updateHistoryAfterAction) }
        return ObservationToken { [weak self] in
            self?.updateHistoryAfterActionObservers.removeValue(forKey: id)
        }
    }

    func observeLanguage(
        initial: Bool = true, _ handler: @escaping (AppLanguage) -> Void
    ) -> ObservationToken {
        let id = UUID()
        languageObservers[id] = handler
        if initial { handler(language) }
        return ObservationToken { [weak self] in
            self?.languageObservers.removeValue(forKey: id)
        }
    }

    func observeShowMenuBarIcon(
        initial: Bool = true, _ handler: @escaping (Bool) -> Void
    ) -> ObservationToken {
        let id = UUID()
        showMenuBarIconObservers[id] = handler
        if initial { handler(showMenuBarIcon) }
        return ObservationToken { [weak self] in
            self?.showMenuBarIconObservers.removeValue(forKey: id)
        }
    }

    var savedClipboardPause: (isPaused: Bool, until: Date?) {
        (
            defaults.bool(forKey: Key.clipboardPaused),
            defaults.object(forKey: Key.clipboardPauseUntil) as? Date
        )
    }

    func saveClipboardPause(until date: Date?) {
        defaults.set(true, forKey: Key.clipboardPaused)
        if let date {
            defaults.set(date, forKey: Key.clipboardPauseUntil)
        } else {
            defaults.removeObject(forKey: Key.clipboardPauseUntil)
        }
    }

    func clearClipboardPause() {
        defaults.removeObject(forKey: Key.clipboardPaused)
        defaults.removeObject(forKey: Key.clipboardPauseUntil)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        updateHistoryAfterAction = defaults.object(forKey: Key.updateHistoryAfterAction) as? Bool ?? true
        clipboardRetention =
            ClipboardRetention(rawValue: defaults.integer(forKey: Key.clipboardRetention))
            ?? .threeMonths
        clipboardDisabledApps =
            defaults.stringArray(forKey: Key.clipboardDisabledApps)
            ?? ["com.apple.keychainaccess", "com.apple.Passwords"]
        launchAtLogin = LaunchAtLogin.isEnabled
        renderMarkdown = defaults.object(forKey: Key.renderMarkdown) as? Bool ?? true
        imageTextSearchEnabled =
            defaults.object(forKey: Key.imageTextSearchEnabled) as? Bool ?? true
        language =
            defaults.string(forKey: Key.language).flatMap(AppLanguage.init(rawValue:)) ?? .system
        appearance =
            defaults.string(forKey: Key.appearance).flatMap(AppAppearance.init(rawValue:))
            ?? .system
        pinnedImageSize =
            defaults.string(forKey: Key.pinnedImageSize).flatMap(PinnedImageSize.init(rawValue:))
            ?? .medium
        showMenuBarIcon = defaults.object(forKey: Key.showMenuBarIcon) as? Bool ?? true
        animateMenuBarIconOnCopy =
            defaults.object(forKey: Key.animateMenuBarIconOnCopy) as? Bool ?? true
        soundEffectsEnabled = defaults.object(forKey: Key.soundEffectsEnabled) as? Bool ?? true
        universalClipboardSoundEnabled = defaults.bool(forKey: Key.universalClipboardSoundEnabled)
        copySoundEffect =
            defaults.object(forKey: Key.copySoundEffect) == nil
            ? .woodTap
            : CopySoundEffect(rawValue: defaults.integer(forKey: Key.copySoundEffect)) ?? .woodTap
        hapticFeedbackEnabled =
            defaults.object(forKey: Key.hapticFeedbackEnabled) as? Bool ?? true
    }
}
