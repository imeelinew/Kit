import AppKit
import QuartzCore

/// Menu bar status item: `arrow.trianglehead.clockwise` template icon, left-click toggles the palette,
/// right-click offers About, Settings, an update check, clipboard monitoring pause, and Quit.
/// Spins clockwise on successful copies.
@MainActor
final class MenuBarController: NSObject {
    private unowned let core: AppCore
    private var settings: AppSettings { core.settings }
    private var statusItem: NSStatusItem?
    private var spinTimer: Timer?
    private var spinningImage: NSImage?
    private var spinStartedAt: CFTimeInterval = 0
    private var visibilityObserver: ObservationToken?
    private var languageObserver: ObservationToken?

    init(core: AppCore) {
        self.core = core
        super.init()
        visibilityObserver = core.settings.observeShowMenuBarIcon { [weak self] show in
            self?.setVisible(show)
        }
        languageObserver = core.settings.observeLanguage { [weak self] _ in
            self?.applyLocalizedChrome()
        }
    }

    func start() {
        setVisible(settings.showMenuBarIcon)
    }

    func spin() {
        guard spinTimer == nil, let button = statusItem?.button, let image = button.image else {
            return
        }
        spinningImage = image
        spinStartedAt = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60.0, target: self,
                          selector: #selector(advanceSpin(_:)), userInfo: nil, repeats: true)
        spinTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func advanceSpin(_ timer: Timer) {
        guard let button = statusItem?.button, let image = spinningImage else {
            timer.invalidate()
            spinTimer = nil
            spinningImage = nil
            return
        }
        let progress = min((CACurrentMediaTime() - spinStartedAt) / 0.35, 1)
        if progress >= 1 {
            button.image = image
            timer.invalidate()
            spinTimer = nil
            spinningImage = nil
            return
        }
        let eased = 1 - pow(1 - progress, 3)
        button.image = MenuBarIcon.rotatedImage(image, degrees: -360 * eased)
    }

    private func setVisible(_ visible: Bool) {
        if visible {
            installIfNeeded()
        } else {
            remove()
        }
    }

    private func installIfNeeded() {
        if statusItem != nil { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else {
            NSStatusBar.system.removeStatusItem(item)
            return
        }
        button.image = MenuBarIcon.symbolImage
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.target = self
        button.action = #selector(handleClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        statusItem = item
        applyLocalizedChrome()
    }

    private func remove() {
        guard let statusItem else { return }
        spinTimer?.invalidate()
        spinTimer = nil
        spinningImage = nil
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
    }

    private func applyLocalizedChrome() {
        let title = AppLocalization.string("Kit", locale: settings.language.locale)
        statusItem?.button?.setAccessibilityLabel(title)
        statusItem?.button?.toolTip = title
    }

    @objc private func handleClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            core.togglePalette()
            return
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .rightMouseUp || modifiers.contains(.control) {
            popMenu()
        } else {
            core.togglePalette()
        }
    }

    private func popMenu() {
        guard let button = statusItem?.button else { return }
        let menu = makeMenu()
        // Popping through standard status-item tracking instead of NSMenu.popUpContextMenu:
        // the legacy path resolves the menu's appearance separately from the app and can
        // render a dark menu in light mode (macOS 26+ menu rendering regression).
        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    private func makeMenu() -> NSMenu {
        let locale = settings.language.locale
        let menu = NSMenu()

        func item(
            _ title: String, action: Selector?, key: String = "", symbol: String? = nil,
            representedObject: Any? = nil
        ) -> NSMenuItem {
            let entry = NSMenuItem(
                title: AppLocalization.string(title, locale: locale),
                action: action, keyEquivalent: key)
            entry.target = action == nil ? nil : self
            entry.representedObject = representedObject
            if let symbol {
                entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                if #available(macOS 27.0, *) { entry.preferredImageVisibility = .visible }
            }
            return entry
        }

        menu.addItem(item("About Kit", action: #selector(showAbout)))
        menu.addItem(item("Settings…", action: #selector(openSettings), key: ",", symbol: "gear"))
        menu.addItem(.separator())

        if core.isClipboardPaused {
            menu.addItem(item("Resume Kit", action: #selector(resumeClipboard)))
        } else {
            let pauseItem = item("Pause Kit", action: nil)
            let pauseMenu = NSMenu()
            pauseMenu.addItem(item("Pause", action: #selector(pauseClipboard(_:))))
            pauseMenu.addItem(.separator())
            let durations: [(String, Double)] = [
                ("For 15 Minutes", 900), ("For 30 Minutes", 1_800),
                ("For 1 Hour", 3_600), ("For 3 Hours", 10_800), ("For 8 Hours", 28_800),
            ]
            for (title, seconds) in durations {
                pauseMenu.addItem(item(
                    title, action: #selector(pauseClipboard(_:)),
                    representedObject: NSNumber(value: seconds)))
            }
            pauseItem.submenu = pauseMenu
            menu.addItem(pauseItem)
        }

        menu.addItem(.separator())
        menu.addItem(item("Check for Updates", action: #selector(checkForUpdates)))
        menu.addItem(.separator())
        menu.addItem(item("Quit Kit…", action: #selector(quit), key: "q"))
        return menu
    }

    @objc private func pauseClipboard(_ sender: NSMenuItem) {
        let duration = (sender.representedObject as? NSNumber)?.doubleValue
        core.pauseClipboard(until: duration.map { Date().addingTimeInterval($0) })
    }

    @objc private func resumeClipboard() {
        core.resumeClipboard()
    }

    @objc private func showAbout() {
        core.showAbout()
    }

    @objc private func openSettings() {
        core.showSettings()
    }

    @objc private func checkForUpdates() {
        core.checkForUpdates()
    }

    @objc private func quit() {
        core.requestQuit()
    }
}

/// Keep every animation frame in the status button's image canvas so its placement never changes.
private enum MenuBarIcon {
    // Pixel-calibrated vertical offset for `arrow.trianglehead.clockwise` (13.5pt semibold in an
    // 18×18 canvas) so its rendered ink aligns symmetrically with neighboring menu bar icons.
    private static let verticalOffset: CGFloat = 0.75
    private static let spinPivotOffset: CGFloat = -0.25
    private static let canvasSize: CGFloat = 18

    static func rotatedImage(_ image: NSImage, degrees: Double) -> NSImage {
        let rotated = NSImage(size: image.size, flipped: false) { bounds in
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: bounds.midX, yBy: bounds.midY + Self.spinPivotOffset)
            transform.rotate(byDegrees: degrees)
            transform.translateX(by: -bounds.midX, yBy: -bounds.midY - Self.spinPivotOffset)
            transform.concat()
            image.draw(in: bounds)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        rotated.isTemplate = true
        return rotated
    }

    static var symbolImage: NSImage {
        guard
            let base = NSImage(
                systemSymbolName: "arrow.trianglehead.clockwise",
                accessibilityDescription: nil
            )
        else { return NSImage() }
        let configuration = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        let symbol = base.withSymbolConfiguration(configuration) ?? base
        let side = max(Self.canvasSize, max(symbol.size.width, symbol.size.height))
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { bounds in
            let symbolRect = NSRect(
                x: (bounds.width - symbol.size.width) / 2,
                y: (bounds.height - symbol.size.height) / 2 + Self.verticalOffset,
                width: symbol.size.width,
                height: symbol.size.height
            )
            symbol.draw(in: symbolRect)
            return true
        }
        image.isTemplate = true
        return image
    }
}
