import AppKit
import Carbon.HIToolbox
import SwiftUI
import Synchronization

extension Notification.Name {
    static let kitShortcutDidChange = Self("Kit.shortcutDidChange")
}

// MARK: - Native AppShortcut Value Type (Zero Third-Party Dependencies)

struct AppShortcut: Codable, Hashable, Sendable {
    static let supportedModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    let keyCode: UInt32
    let modifiers: UInt32

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = UInt32(keyCode)
        self.modifiers = UInt32(modifiers.intersection(Self.supportedModifiers).rawValue)
    }

    init?(event: NSEvent) {
        let code = Int(event.keyCode)
        guard !Self.modifierOnlyKeyCodes.contains(code) else { return nil }
        let mods = event.modifierFlags.intersection(Self.supportedModifiers)
        self.keyCode = UInt32(code)
        self.modifiers = UInt32(mods.rawValue)
    }

    var modifierFlags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: UInt(modifiers)).intersection(Self.supportedModifiers)
    }

    var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        let flags = modifierFlags
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    var displayString: String {
        Self.modifierSymbols(for: modifierFlags) + Self.keyDisplayName(for: Int(keyCode))
    }

    /// Key equivalent string suitable for `NSMenuItem.keyEquivalent`.
    var menuKeyEquivalent: String {
        Self.menuKeyEquivalentString(for: Int(keyCode))
    }

    static func modifierSymbols(for flags: NSEvent.ModifierFlags) -> String {
        var out = ""
        if flags.contains(.control) { out += "⌃" }
        if flags.contains(.option) { out += "⌥" }
        if flags.contains(.shift) { out += "⇧" }
        if flags.contains(.command) { out += "⌘" }
        return out
    }

    static func isFunctionKey(keyCode: Int) -> Bool {
        Self.functionKeyNames[keyCode] != nil
    }

    /// Single keys (optionally with Shift) safe to bind inside the palette without a Command/Option/Control chord.
    static func isPaletteSingleKey(keyCode: Int) -> Bool {
        switch keyCode {
        case kVK_Space, kVK_Tab, kVK_Delete, kVK_ForwardDelete:
            return true
        default:
            return false
        }
    }

    /// True when this shortcut uses no primary modifier and is a text-editing key (Space / Backspace / Delete),
    /// so the search box should receive it while search is expanded.
    var isTextEditingSingleKey: Bool {
        guard modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        let code = Int(keyCode)
        return code != kVK_Tab && !Self.isFunctionKey(keyCode: code)
    }

    private static let modifierOnlyKeyCodes: Set<Int> = [
        kVK_Command, kVK_RightCommand,
        kVK_Shift, kVK_RightShift,
        kVK_Option, kVK_RightOption,
        kVK_Control, kVK_RightControl,
        kVK_CapsLock, kVK_Function,
    ]

    private static let functionKeyNames: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
        kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16",
        kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static let specialKeyNames: [Int: String] = [
        kVK_Space: "Space",
        kVK_Return: "↵",
        kVK_ANSI_KeypadEnter: "⌤",
        kVK_Tab: "⇥",
        kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋",
        kVK_LeftArrow: "←",
        kVK_RightArrow: "→",
        kVK_UpArrow: "↑",
        kVK_DownArrow: "↓",
        kVK_Home: "↖",
        kVK_End: "↘",
        kVK_PageUp: "⇞",
        kVK_PageDown: "⇟",
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
        kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
        kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
        kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
        kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=",
        kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Backslash: "\\", kVK_ANSI_Semicolon: ";",
        kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",",
        kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
        kVK_ANSI_Grave: "`",
    ]

    static func keyDisplayName(for keyCode: Int) -> String {
        if let name = functionKeyNames[keyCode] ?? specialKeyNames[keyCode] {
            return name
        }
        return translatedKeyCharacter(for: keyCode)?.uppercased() ?? "Key \(keyCode)"
    }

    private static func menuKeyEquivalentString(for keyCode: Int) -> String {
        switch keyCode {
        case kVK_Return, kVK_ANSI_KeypadEnter: return "\r"
        case kVK_Delete: return "\u{8}"
        case kVK_ForwardDelete: return String(UnicodeScalar(NSDeleteFunctionKey)!)
        case kVK_Space: return " "
        case kVK_Tab: return "\t"
        case kVK_UpArrow: return String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case kVK_DownArrow: return String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case kVK_LeftArrow: return String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case kVK_RightArrow: return String(UnicodeScalar(NSRightArrowFunctionKey)!)
        default:
            if let special = specialKeyNames[keyCode], special.count == 1 {
                return special.lowercased()
            }
            return translatedKeyCharacter(for: keyCode)?.lowercased() ?? ""
        }
    }

    private static func translatedKeyCharacter(for keyCode: Int) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let rawLayout = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let layoutData = unsafeBitCast(rawLayout, to: CFData.self)
        guard let bytePtr = CFDataGetBytePtr(layoutData) else { return nil }
        let layoutPtr = bytePtr.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { $0 }
        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = UCKeyTranslate(
            layoutPtr, UInt16(keyCode), UInt16(kUCKeyActionDisplay),
            0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKeyState, chars.count, &length, &chars)
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }
}

// MARK: - Native Carbon Global Hotkey Manager

@MainActor
final class GlobalHotkeyManager {
    static let shared = GlobalHotkeyManager()

    private static let hotKeySignature: OSType = 0x4B49_5421 // 'KIT!'
    private static let hotKeyIDValue: UInt32 = 1

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    private var registeredShortcut: AppShortcut?
    private var handler: (@MainActor () -> Void)?
    private var pauseDepth = 0

    private init() {}

    func start(shortcut: AppShortcut?, onTrigger: @escaping @MainActor () -> Void) {
        handler = onTrigger
        registeredShortcut = shortcut
        installEventHandlerIfNeeded()
        applyRegistration()
    }

    func updateShortcut(_ shortcut: AppShortcut?) {
        registeredShortcut = shortcut
        applyRegistration()
    }

    func pause() {
        pauseDepth += 1
        if pauseDepth == 1 {
            unregisterCurrentHotKey()
        }
    }

    func resume() {
        guard pauseDepth > 0 else { return }
        pauseDepth -= 1
        if pauseDepth == 0 {
            applyRegistration()
        }
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let callback: EventHandlerUPP = { _, event, _ -> OSStatus in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard err == noErr,
                hotKeyID.signature == GlobalHotkeyManager.hotKeySignature,
                hotKeyID.id == GlobalHotkeyManager.hotKeyIDValue
            else { return OSStatus(eventNotHandledErr) }

            MainActor.assumeIsolated {
                GlobalHotkeyManager.shared.handleHotKeyPressed()
            }
            return noErr
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )
    }

    private func handleHotKeyPressed() {
        guard pauseDepth == 0 else { return }
        handler?()
    }

    private func applyRegistration() {
        unregisterCurrentHotKey()
        guard pauseDepth == 0, let shortcut = registeredShortcut else { return }
        let hotKeyID = EventHotKeyID(
            signature: Self.hotKeySignature,
            id: Self.hotKeyIDValue
        )
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRef = ref
        }
    }

    private func unregisterCurrentHotKey() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }
}

// MARK: - Unified Kit Shortcuts Registry (Global + Palette Local)

enum KitShortcut: String, CaseIterable, Identifiable {
    // Global activation
    case toggleClipboard = "toggleClipboard"

    // Navigation & filtering inside the palette
    case focusSearch = "focusSearch"
    case previousStack = "previousStack"
    case nextStack = "nextStack"
    case showPreviousType = "showPreviousType"
    case showNextType = "showNextType"

    // Item actions inside the palette
    case actions = "actions"
    case quickLook = "quickLook"
    case copyToClipboard = "copyToClipboard"
    case pinToScreen = "pinToScreen"
    case toggleFavorite = "toggleFavorite"
    case deleteEntry = "deleteEntry"

    var id: String { rawValue }
    var isGlobal: Bool { self == .toggleClipboard }

    /// Standard editing & fixed palette shortcuts that custom bindings cannot overwrite.
    static let reservedShortcuts: Set<AppShortcut> = [
        AppShortcut(keyCode: kVK_Return, modifiers: [.shift]),
        AppShortcut(keyCode: kVK_ANSI_KeypadEnter, modifiers: [.shift]),
        AppShortcut(keyCode: kVK_ANSI_Z, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_Comma, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_Q, modifiers: [.command]),
        AppShortcut(keyCode: kVK_Delete, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_C, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_X, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_V, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_A, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_1, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_2, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_3, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_4, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_5, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_6, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_7, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_8, modifiers: [.command]),
        AppShortcut(keyCode: kVK_ANSI_9, modifiers: [.command]),
    ]

    var storageKey: String {
        "KitShortcut_\(rawValue)"
    }

    var defaultShortcut: AppShortcut? {
        switch self {
        case .toggleClipboard: AppShortcut(keyCode: kVK_Space, modifiers: [.option])
        case .focusSearch: AppShortcut(keyCode: kVK_ANSI_F, modifiers: [.command])
        case .previousStack: AppShortcut(keyCode: kVK_Tab, modifiers: [.shift])
        case .nextStack: AppShortcut(keyCode: kVK_Tab, modifiers: [])
        case .showPreviousType: AppShortcut(keyCode: kVK_UpArrow, modifiers: [.option, .command])
        case .showNextType: AppShortcut(keyCode: kVK_DownArrow, modifiers: [.option, .command])
        case .actions: AppShortcut(keyCode: kVK_ANSI_K, modifiers: [.command])
        case .quickLook: AppShortcut(keyCode: kVK_Space, modifiers: [])
        case .copyToClipboard: AppShortcut(keyCode: kVK_Return, modifiers: [.command])
        case .pinToScreen: AppShortcut(keyCode: kVK_ANSI_P, modifiers: [.command])
        case .toggleFavorite: AppShortcut(keyCode: kVK_ANSI_D, modifiers: [.command])
        case .deleteEntry: AppShortcut(keyCode: kVK_Delete, modifiers: [])
        }
    }

    private struct CacheKey: Hashable {
        let defaultsID: ObjectIdentifier
        let shortcut: KitShortcut
    }
    private static let cache = Mutex<[CacheKey: AppShortcut?]>([:])

    static func invalidateCache(for defaults: UserDefaults? = nil) {
        cache.withLock { store in
            if let defaults {
                let id = ObjectIdentifier(defaults)
                store = store.filter { $0.key.defaultsID != id }
            } else {
                store.removeAll()
            }
        }
    }

    var shortcut: AppShortcut? {
        shortcut(from: .standard)
    }

    func shortcut(from defaults: UserDefaults) -> AppShortcut? {
        let key = CacheKey(defaultsID: ObjectIdentifier(defaults), shortcut: self)
        if let hit = Self.cache.withLock({ $0[key] }) {
            return hit
        }
        let resolved: AppShortcut?
        if let stored = defaults.object(forKey: storageKey) {
            if let data = stored as? Data,
                let decoded = try? JSONDecoder().decode(AppShortcut.self, from: data)
            {
                resolved = decoded
            } else {
                resolved = nil
            }
        } else {
            resolved = defaultShortcut
        }
        Self.cache.withLock { $0[key] = resolved }
        return resolved
    }

    @MainActor
    func setShortcut(_ shortcut: AppShortcut?, in defaults: UserDefaults = .standard) {
        if let shortcut {
            // Clear any conflicting binding on another action so rebinding always succeeds cleanly.
            for other in Self.allCases where other != self && other.shortcut(from: defaults) == shortcut {
                other.storeRaw(nil, in: defaults)
            }
            storeRaw(shortcut, in: defaults)
        } else {
            storeRaw(nil, in: defaults)
        }
    }

    @MainActor
    private func storeRaw(_ shortcut: AppShortcut?, in defaults: UserDefaults) {
        if let shortcut {
            guard let data = try? JSONEncoder().encode(shortcut) else { return }
            defaults.set(data, forKey: storageKey)
        } else if defaultShortcut != nil {
            defaults.set(false, forKey: storageKey)
        } else {
            defaults.removeObject(forKey: storageKey)
        }
        Self.cache.withLock {
            $0[CacheKey(defaultsID: ObjectIdentifier(defaults), shortcut: self)] = shortcut
        }
        if isGlobal && defaults === UserDefaults.standard {
            GlobalHotkeyManager.shared.updateShortcut(shortcut)
        }
        NotificationCenter.default.post(
            name: .kitShortcutDidChange,
            object: nil,
            userInfo: ["shortcut": self]
        )
    }

    var isDefault: Bool {
        shortcut == defaultShortcut
    }

    @MainActor
    func resetToDefault(in defaults: UserDefaults = .standard) {
        if let defaultShortcut {
            for other in Self.allCases where other != self && other.shortcut(from: defaults) == defaultShortcut {
                other.storeRaw(nil, in: defaults)
            }
        }
        defaults.removeObject(forKey: storageKey)
        Self.cache.withLock {
            $0[CacheKey(defaultsID: ObjectIdentifier(defaults), shortcut: self)] = defaultShortcut
        }
        if isGlobal && defaults === UserDefaults.standard {
            GlobalHotkeyManager.shared.updateShortcut(defaultShortcut)
        }
        NotificationCenter.default.post(
            name: .kitShortcutDidChange,
            object: nil,
            userInfo: ["shortcut": self]
        )
    }

    @MainActor
    static func resetAllToDefaults(in defaults: UserDefaults = .standard) {
        for entry in allCases {
            defaults.removeObject(forKey: entry.storageKey)
        }
        invalidateCache(for: defaults)
        if defaults === UserDefaults.standard {
            GlobalHotkeyManager.shared.updateShortcut(KitShortcut.toggleClipboard.shortcut(from: defaults))
        }
        NotificationCenter.default.post(name: .kitShortcutDidChange, object: nil)
    }

    static func isAllowed(_ candidate: AppShortcut, for target: KitShortcut) -> Bool {
        if target.isGlobal {
            // Global hotkey only blocks standard window-quit/settings chords on bare Command.
            let forbiddenGlobal: Set<AppShortcut> = [
                AppShortcut(keyCode: kVK_ANSI_Q, modifiers: [.command]),
                AppShortcut(keyCode: kVK_ANSI_W, modifiers: [.command]),
                AppShortcut(keyCode: kVK_ANSI_H, modifiers: [.command]),
                AppShortcut(keyCode: kVK_ANSI_M, modifiers: [.command]),
                AppShortcut(keyCode: kVK_ANSI_Comma, modifiers: [.command]),
            ]
            return !forbiddenGlobal.contains(candidate)
        }
        return !reservedShortcuts.contains(candidate)
    }

    func matches(_ eventShortcut: AppShortcut?, defaults: UserDefaults = .standard) -> Bool {
        guard let eventShortcut, let bound = shortcut(from: defaults) else { return false }
        return eventShortcut == bound
    }
}

// MARK: - Modern Native AppKit Shortcut Recorder Pill

@MainActor
final class ShortcutRecorderControl: NSView {
    /// Tracks whichever recorder is currently capturing keys so window shortcuts (`⌘W`) yield to it.
    private(set) static weak var activeRecorder: ShortcutRecorderControl?

    var targetShortcut: KitShortcut {
        didSet {
            guard targetShortcut != oldValue else { return }
            refreshUI()
        }
    }

    var locale: Locale {
        didSet {
            guard locale != oldValue else { return }
            refreshUI()
        }
    }

    private let label = NSTextField(labelWithString: "")
    private let clearButton = NSButton()
    private var isRecording = false
    private var isHovered = false
    private var liveModifiers: NSEvent.ModifierFlags = []
    private var eventMonitor: Any?
    private var changeObserver: NSObjectProtocol?
    private var windowResignObserver: NSObjectProtocol?
    private var trackingArea: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 136, height: 26) }

    init(shortcut: KitShortcut, locale: Locale) {
        self.targetShortcut = shortcut
        self.locale = locale
        super.init(frame: NSRect(x: 0, y: 0, width: 136, height: 26))
        wantsLayer = true
        setupViews()
        refreshUI()

        changeObserver = NotificationCenter.default.addObserver(
            forName: .kitShortcutDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshUI() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        stopRecording()
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        if let windowResignObserver { NotificationCenter.default.removeObserver(windowResignObserver) }
    }

    private func setupViews() {
        label.font = .systemFont(ofSize: 12.5, weight: .medium)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        let clearImage = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
        clearButton.image = clearImage
        clearButton.isBordered = false
        clearButton.bezelStyle = .inline
        clearButton.contentTintColor = .tertiaryLabelColor
        clearButton.target = self
        clearButton.action = #selector(clearShortcut)
        clearButton.translatesAutoresizingMaskIntoConstraints = false

        addSubview(label)
        addSubview(clearButton)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: 128),
            heightAnchor.constraint(equalToConstant: 26),

            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),

            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 16),
            clearButton.heightAnchor.constraint(equalToConstant: 16),
        ])
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateLayerStyle()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateLayerStyle()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let windowResignObserver {
            NotificationCenter.default.removeObserver(windowResignObserver)
            self.windowResignObserver = nil
        }
        guard let window else {
            stopRecording()
            return
        }
        windowResignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopRecording() }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLayerStyle()
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if !clearButton.isHidden, clearButton.frame.insetBy(dx: -3, dy: -3).contains(local) {
            clearShortcut()
            return
        }
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    @objc private func clearShortcut() {
        stopRecording()
        targetShortcut.setShortcut(nil)
        refreshUI()
    }

    private func startRecording() {
        if let other = Self.activeRecorder, other !== self {
            other.stopRecording()
        }
        guard let window else { return }
        window.makeFirstResponder(self)
        isRecording = true
        liveModifiers = []
        Self.activeRecorder = self
        GlobalHotkeyManager.shared.pause()

        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                self?.handleMonitoredEvent(event) ?? false
            }
            return consumed ? nil : event
        }
        refreshUI()
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        liveModifiers = []
        if Self.activeRecorder === self {
            Self.activeRecorder = nil
        }
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        GlobalHotkeyManager.shared.resume()
        refreshUI()
    }

    private func handleMonitoredEvent(_ event: NSEvent) -> Bool {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            let local = convert(event.locationInWindow, from: nil)
            if event.window !== self.window || !bounds.contains(local) {
                stopRecording()
            }
            return false
        }

        if event.type == .flagsChanged {
            liveModifiers = event.modifierFlags.intersection(AppShortcut.supportedModifiers)
            refreshUI()
            return true
        }

        guard event.type == .keyDown else { return false }

        let modifiers = event.modifierFlags.intersection(AppShortcut.supportedModifiers)
        let keyCode = Int(event.keyCode)

        if modifiers.isEmpty && keyCode == kVK_Escape {
            stopRecording()
            return true
        }

        let hasPrimaryModifier = !modifiers.subtracting([.shift]).isEmpty
        let allowedSingleKey = !targetShortcut.isGlobal && AppShortcut.isPaletteSingleKey(keyCode: keyCode)
        guard (hasPrimaryModifier || AppShortcut.isFunctionKey(keyCode: keyCode) || allowedSingleKey),
            let candidate = AppShortcut(event: event)
        else {
            NSSound.beep()
            return true
        }

        guard KitShortcut.isAllowed(candidate, for: targetShortcut) else {
            NSSound.beep()
            return true
        }

        targetShortcut.setShortcut(candidate)
        stopRecording()
        return true
    }

    private func refreshUI() {
        if isRecording {
            if liveModifiers.isEmpty {
                label.stringValue = AppLocalization.string("Press Shortcut", locale: locale)
                label.textColor = .controlAccentColor
            } else {
                label.stringValue = AppShortcut.modifierSymbols(for: liveModifiers) + "…"
                label.textColor = .labelColor
            }
            clearButton.isHidden = true
        } else if let bound = targetShortcut.shortcut {
            label.stringValue = bound.displayString
            label.textColor = .labelColor
            clearButton.isHidden = false
        } else {
            label.stringValue = AppLocalization.string("Record Shortcut", locale: locale)
            label.textColor = .tertiaryLabelColor
            clearButton.isHidden = true
        }
        updateLayerStyle()
    }

    private func updateLayerStyle() {
        guard let layer else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = 13
        layer.cornerCurve = .continuous
        if isRecording {
            layer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.18 : 0.10).cgColor
            layer.borderColor = NSColor.controlAccentColor.cgColor
            layer.borderWidth = 1.5
        } else {
            let fillAlpha: CGFloat = isHovered ? (isDark ? 0.14 : 0.085) : (isDark ? 0.10 : 0.055)
            layer.backgroundColor = (isDark ? NSColor.white : NSColor.black).withAlphaComponent(fillAlpha).cgColor
            layer.borderColor = (isDark ? NSColor.white : NSColor.black).withAlphaComponent(isDark ? 0.12 : 0.09).cgColor
            layer.borderWidth = 0.5
        }
        CATransaction.commit()
    }
}

private struct KitShortcutRecorder: NSViewRepresentable {
    let shortcut: KitShortcut
    @Environment(\.locale) private var locale

    func makeNSView(context: Context) -> ShortcutRecorderControl {
        ShortcutRecorderControl(shortcut: shortcut, locale: locale)
    }

    func updateNSView(_ nsView: ShortcutRecorderControl, context: Context) {
        nsView.targetShortcut = shortcut
        nsView.locale = locale
    }
}

// MARK: - Shortcuts Settings Page

struct ShortcutsSettingsView: View {
    var body: some View {
        PreferencesForm {
            Section {
                ShortcutSettingRow(label: "Show Kit", shortcut: .toggleClipboard)
            } header: {
                Text("Global")
            } footer: {
                Text("Press this shortcut from any app to show or hide Kit.")
            }

            Section("Navigation") {
                ShortcutSettingRow(label: "Search", shortcut: .focusSearch)
                ShortcutSettingRow(label: "Previous Stack", shortcut: .previousStack)
                ShortcutSettingRow(label: "Next Stack", shortcut: .nextStack)
                ShortcutSettingRow(label: "Previous Type", shortcut: .showPreviousType)
                ShortcutSettingRow(label: "Next Type", shortcut: .showNextType)
            }

            Section {
                ShortcutSettingRow(label: "Action Menu", shortcut: .actions)
                ShortcutSettingRow(label: "Preview", shortcut: .quickLook)
                ShortcutSettingRow(label: "Copy", shortcut: .copyToClipboard)
                ShortcutSettingRow(label: "Float", shortcut: .pinToScreen)
                ShortcutSettingRow(label: "Toggle Favorites", shortcut: .toggleFavorite)
                ShortcutSettingRow(label: "Delete", shortcut: .deleteEntry)
            } header: {
                Text("Card Actions")
            } footer: {
                Text("Hover over any customized shortcut to reset it to its default.")
            }
        }
    }
}

private struct ShortcutSettingRow: View {
    let label: LocalizedStringKey
    let shortcut: KitShortcut
    @State private var isRowHovered = false
    @State private var isResetHovered = false
    @State private var isCustom: Bool

    init(label: LocalizedStringKey, shortcut: KitShortcut) {
        self.label = label
        self.shortcut = shortcut
        _isCustom = State(initialValue: !shortcut.isDefault)
    }

    private var showsResetButton: Bool {
        isCustom && isRowHovered
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                Button(action: {
                    shortcut.resetToDefault()
                }) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isResetHovered ? Color.primary : Color.secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            Circle()
                                .fill(Color.primary.opacity(isResetHovered ? 0.11 : 0.06))
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { isResetHovered = $0 }
                .opacity(showsResetButton ? 1 : 0)
                .scaleEffect(showsResetButton ? 1 : 0.86)
                .allowsHitTesting(showsResetButton)
                .animation(.easeOut(duration: 0.14), value: showsResetButton)
                .help(Text("Reset to Default"))
                .accessibilityLabel(Text("Reset to Default"))

                KitShortcutRecorder(shortcut: shortcut)
                    .fixedSize()
            }
            .textSelection(.disabled)
        }
        .contentShape(Rectangle())
        .onHover { isRowHovered = $0 }
        .onReceive(NotificationCenter.default.publisher(for: .kitShortcutDidChange)) { _ in
            isCustom = !shortcut.isDefault
        }
    }
}
