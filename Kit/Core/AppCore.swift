import AppKit
import KeyboardShortcuts

@MainActor
final class AppCore {
    static let shared = AppCore()

    let settings = AppSettings()
    lazy var updateService = UpdateService(settings: settings)
    let clipboardStore: ClipboardStore
    let clipboardManager: ClipboardManager
    lazy var palette = PaletteViewModel(core: self)
    let systemClipboardHistory = SystemClipboardHistory()
    var isClipboardPaused: Bool { clipboardManager.isPaused }

    private lazy var windowController = PaletteWindowController(core: self)
    private let activationPolicy = ActivationPolicyCoordinator()
    private lazy var pinnedWindows = PinnedWindowController(core: self)
    private lazy var settingsWindowController = KitSettingsWindowController(
        core: self,
        activationPolicy: activationPolicy
    )
    private lazy var menuBarController = MenuBarController(core: self)
    private let copySoundPlayer = CopySoundPlayer()
    private var transferTask: Task<Void, Never>?
    private var transferGeneration = UUID()
    private var clipboardResumeTask: Task<Void, Never>?
    private var imageTextSearchObserver: ObservationToken?
    private var historyAfterActionObserver: ObservationToken?

    private convenience init() {
        self.init(clipboardStore: ClipboardStore())
    }

    init(clipboardStore: ClipboardStore) {
        self.clipboardStore = clipboardStore
        clipboardManager = ClipboardManager(store: clipboardStore, settings: settings)
        imageTextSearchObserver = settings.observeImageTextSearchEnabled { [weak clipboardStore] enabled in
            clipboardStore?.setImageTextSearchEnabled(enabled)
        }
        historyAfterActionObserver = settings.observeUpdateHistoryAfterAction { [weak clipboardStore] enabled in
            clipboardStore?.updateHistoryAfterAction = enabled
        }
    }

    func start() {
        NerdSymbolsFont.register()
        activationPolicy.reset()
        settings.appearance.apply()
        updateService.start()
        clipboardStore.maxAge = settings.clipboardRetention.maxAge
        clipboardStore.load()
        clipboardManager.onItemCaptured = { [weak self] isUniversalClipboard in
            self?.handleCopySucceeded(isUniversalClipboard: isUniversalClipboard)
        }
        clipboardManager.start()
        let savedPause = settings.savedClipboardPause
        if savedPause.isPaused {
            if let until = savedPause.until, until <= Date() {
                settings.clearClipboardPause()
            } else {
                pauseClipboard(until: savedPause.until)
            }
        }
        menuBarController.start()
        windowController.prewarm()

        KeyboardShortcuts.onKeyDown(for: .toggleClipboard) { [weak self] in
            guard let self, Self.shouldHandleToggleHotkey(event: NSApp.currentEvent) else { return }
            togglePalette()
        }
    }

    static func shouldHandleToggleHotkey(event: NSEvent?) -> Bool {
        guard let event, event.type == .keyDown else { return true }
        return !event.isARepeat
    }

    func togglePalette() {
        if windowController.isVisible || windowController.isPresenting {
            hidePalette()
        } else {
            showPalette()
        }
    }

    func showPalette() {
        windowController.show()
    }

    func hidePalette(restoreFocus: Bool = true, cancelTransfer: Bool = true) {
        if cancelTransfer {
            transferTask?.cancel()
            transferTask = nil
            transferGeneration = UUID()
        }
        windowController.hide(restoreFocus: restoreFocus)
        clipboardStore.publishDeferredHistoryUpdates()
    }

    func handleReopen() {
        if settingsWindowController.isVisible {
            settingsWindowController.focus()
            return
        }
        showPalette()
    }

    func showSettings(tab: SettingsTab = .general) {
        settingsWindowController.show(tab: tab)
    }

    func showAbout() {
        showSettings(tab: .about)
    }

    func pauseClipboard(until date: Date?) {
        clipboardResumeTask?.cancel()
        settings.saveClipboardPause(until: date)
        clipboardManager.setPaused(true)

        guard let date else { return }
        clipboardResumeTask = Task { [weak self] in
            let interval = max(0, date.timeIntervalSinceNow)
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            self?.resumeClipboard()
        }
    }

    func resumeClipboard() {
        clipboardResumeTask?.cancel()
        clipboardResumeTask = nil
        settings.clearClipboardPause()
        clipboardManager.setPaused(false)
    }

    func previewCopySound() {
        guard settings.soundEffectsEnabled else { return }
        copySoundPlayer.play(settings.copySoundEffect)
    }

    func checkForUpdates() {
        updateService.checkForUpdates()
    }

    func runModalAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
        windowController.runModalAlert(alert)
    }

    func runFileAccessPanel(_ panel: NSOpenPanel) -> NSApplication.ModalResponse {
        windowController.runFileAccessPanel(panel)
    }

    var activePalettePanel: PalettePanel? {
        windowController.activePanel
    }

    func performWithNativeMenu(_ body: () -> Void) {
        windowController.isTrackingNativeMenu = true
        defer { windowController.isTrackingNativeMenu = false }
        body()
    }

    func requestQuit() {
        let locale = settings.language.locale
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AppLocalization.string("Quit Kit?", locale: locale)
        alert.informativeText = AppLocalization.string(
            "Kit will stop monitoring the clipboard until you open it again.", locale: locale)
        alert.addButton(withTitle: AppLocalization.string("Quit", locale: locale))
        alert.addButton(withTitle: AppLocalization.string("Cancel", locale: locale))
        alert.buttons.first?.hasDestructiveAction = true

        if alert.runModal() == .alertFirstButtonReturn {
            NSApp.terminate(nil)
        }
    }

    func paste(_ item: ClipboardItem) {
        if let target = windowController.pasteTargetTextField {
            startHidingTransfer { [clipboardStore] willDeliver in
                await Paster.paste(item, store: clipboardStore, into: target, willDeliver: willDeliver)
            }
            return
        }
        guard let previous = windowController.pasteTargetApp else { return }
        startHidingTransfer { [clipboardStore] willDeliver in
            await Paster.paste(
                item, store: clipboardStore, previousApp: previous, willDeliver: willDeliver)
        }
    }

    var hasPasteTarget: Bool {
        windowController.pasteTargetTextField != nil || windowController.pasteTargetApp != nil
    }

    func pasteKeepingWindowOpen(_ item: ClipboardItem) {
        if let target = windowController.pasteTargetTextField {
            startTransfer { [clipboardStore] in
                await Paster.paste(item, store: clipboardStore, into: target, keepingPaletteOpen: true)
            }
            return
        }
        guard let previous = windowController.pasteTargetApp else { return }
        startTransfer { [clipboardStore] in
            await Paster.paste(item, store: clipboardStore, previousApp: previous, keepingPaletteOpen: true)
        }
    }

    func copyToClipboard(_ item: ClipboardItem) {
        startHidingTransfer { [weak self, clipboardStore] willWrite in
            let succeeded = await Paster.copy(item, store: clipboardStore, willWrite: willWrite)
            if succeeded { self?.handleCopySucceeded() }
            return succeeded
        }
    }

    private func startHidingTransfer(
        operation: @escaping @MainActor (_ willHide: () -> Void) async -> Bool
    ) {
        startTransfer { [weak self] in
            guard let self else { return }
            var hidden = false
            let succeeded = await operation {
                hidden = true
                self.hidePalette(restoreFocus: false, cancelTransfer: false)
            }
            guard !Task.isCancelled else {
                if hidden { self.windowController.show() }
                return
            }
            if !succeeded && hidden {
                self.windowController.show()
            }
        }
    }

    func shareImage(_ item: ClipboardItem) {
        guard item.hasImagePreview, windowController.isVisible else { return }
        startTransfer { [weak self] in
            guard let self, !Task.isCancelled else { return }
            if item.isFileBacked {
                guard let access = await ClipboardFileAccess.acquire(item, store: clipboardStore),
                    let url = access.urls.first, !Task.isCancelled else { return }
                windowController.showImageSharePicker(for: url, fileAccess: access)
            } else if let url = clipboardStore.imageURL(for: item),
                ClipboardFileAccess.availability(of: url) == .available
            {
                windowController.showImageSharePicker(for: url as NSURL)
            } else {
                ClipboardFileAccess.showUnavailable()
            }
        }
    }

    func revealClipboardItem(_ item: ClipboardItem, dismissPalette: Bool = true) {
        if item.isFileBacked {
            startTransfer { [weak self] in
                guard let self,
                    let lease = await ClipboardFileAccess.acquire(item, store: self.clipboardStore),
                    !Task.isCancelled else { return }
                defer { withExtendedLifetime(lease) {} }
                if dismissPalette { self.hidePalette(restoreFocus: false, cancelTransfer: false) }
                NSWorkspace.shared.activateFileViewerSelecting(lease.urls.map { $0 as URL })
            }
            return
        }
        let url: URL
        switch item.kind {
        case .image:
            guard let imageURL = clipboardStore.imageURL(for: item) else { return }
            url = imageURL
        case .path:
            guard let text = item.text, let pathURL = ClipboardTextClassifier.fileURL(for: text)
            else { return }
            url = pathURL
        default:
            return
        }
        if dismissPalette { hidePalette(restoreFocus: false) }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        {
            _ = NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func pinToScreen(_ item: ClipboardItem, dismissPalette: Bool = true) {
        guard item.canPinToScreen else { return }
        startTransfer { [weak self] in
            guard let self, !Task.isCancelled else { return }
            if self.pinnedWindows.contains(item.id) {
                if dismissPalette { self.hidePalette(restoreFocus: false, cancelTransfer: false) }
                self.pinnedWindows.reveal(item.id)
                return
            }
            if !item.hasImagePreview, let text = item.text {
                if dismissPalette { self.hidePalette(restoreFocus: false, cancelTransfer: false) }
                self.pinnedWindows.showText(item: item, text: text)
                return
            }
            guard let url = self.clipboardStore.imageURL(for: item) else { return }
            let access: FileAccessLease?
            if item.isFileBacked {
                guard let lease = await ClipboardFileAccess.acquire(item, store: self.clipboardStore)
                else { return }
                access = lease
                _ = await Task.detached { ImageThumbnail.refreshFile(at: url) }.value
            } else {
                access = nil
            }
            defer { withExtendedLifetime(access) {} }
            guard let image = await ImageThumbnail.loadAsync(url, maxPixel: self.pinnedWindows.imageDecodeMaxPixel),
                !Task.isCancelled else {
                if !Task.isCancelled { ClipboardFileAccess.showFailure(filename: url.lastPathComponent) }
                return
            }
            let title = item.displayTitle(locale: self.settings.language.locale)
            if dismissPalette { self.hidePalette(restoreFocus: false, cancelTransfer: false) }
            self.pinnedWindows.showImage(
                itemID: item.id, title: title,
                preferredLongEdge: self.settings.pinnedImageSize.longestEdge,
                image: image)
        }
    }

    private func handleCopySucceeded(isUniversalClipboard: Bool = false) {
        if settings.soundEffectsEnabled && (!isUniversalClipboard || settings.universalClipboardSoundEnabled) {
            copySoundPlayer.play(settings.copySoundEffect)
        }
        if settings.showMenuBarIcon && settings.animateMenuBarIconOnCopy {
            menuBarController.spin()
        }
    }

    private func startTransfer(
        _ operation: @escaping @MainActor () async -> Void
    ) {
        transferTask?.cancel()
        let generation = UUID()
        transferGeneration = generation
        transferTask = Task { [weak self] in
            await operation()
            self?.finishTransfer(generation)
        }
    }

    private func finishTransfer(_ generation: UUID) {
        guard transferGeneration == generation else { return }
        transferTask = nil
    }
}
