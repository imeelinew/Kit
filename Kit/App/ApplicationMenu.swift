import AppKit

/// Installs the standard macOS main menu bar (matching native apps like Rex) so the Settings
/// window and AppKit field editors have full application, file, edit, window, and help menus.
@MainActor
final class ApplicationMenu: NSObject, NSMenuItemValidation {
    private static let repositoryURL = URL(string: "https://github.com/imeelinew/Kit")!

    private weak var core: AppCore?
    private var languageObserver: ObservationToken?

    func install(core: AppCore = .shared) {
        self.core = core
        languageObserver = core.settings.observeLanguage { [weak self] language in
            self?.build(locale: language.locale)
        }
    }

    private func build(locale: Locale) {
        func L(_ key: String) -> String {
            AppLocalization.string(key, locale: locale)
        }

        func hideAutoIcon(_ item: NSMenuItem) {
            if #available(macOS 27.0, *) {
                item.preferredImageVisibility = .hidden
            }
        }

        @discardableResult
        func add(
            _ title: String, action: Selector?, key: String? = nil, to menu: NSMenu,
            target: AnyObject? = nil, modifiers: NSEvent.ModifierFlags = .command
        ) -> NSMenuItem {
            let item = NSMenuItem(title: L(title), action: action, keyEquivalent: key ?? "")
            item.target = target
            item.keyEquivalentModifierMask = modifiers
            hideAutoIcon(item)
            menu.addItem(item)
            return item
        }

        let mainMenu = NSMenu()
        let appMenu = NSMenu(title: "Kit")
        let fileMenu = NSMenu(title: L("File"))
        let editMenu = NSMenu(title: L("Edit"))
        let windowMenu = NSMenu(title: L("Window"))
        let helpMenu = NSMenu(title: L("Help"))

        for menu in [appMenu, fileMenu, editMenu, windowMenu, helpMenu] {
            let item = NSMenuItem()
            item.submenu = menu
            mainMenu.addItem(item)
        }

        // MARK: - Kit (Application Menu)
        add("About Kit", action: #selector(about(_:)), to: appMenu, target: self)
        appMenu.addItem(.separator())
        add("Check for Updates", action: #selector(checkForUpdates(_:)), to: appMenu, target: self)
        appMenu.addItem(.separator())
        add("Settings…", action: #selector(openSettings(_:)), key: ",", to: appMenu, target: self)
        appMenu.addItem(.separator())

        let servicesMenu = NSMenu(title: L("Services"))
        let servicesItem = add("Services", action: nil, to: appMenu)
        servicesItem.submenu = servicesMenu
        appMenu.addItem(.separator())

        add("Hide Kit", action: #selector(NSApplication.hide(_:)), key: "h", to: appMenu, target: NSApp)
        add(
            "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), key: "h",
            to: appMenu, target: NSApp, modifiers: [.command, .option])
        add(
            "Show All", action: #selector(NSApplication.unhideAllApplications(_:)),
            to: appMenu, target: NSApp)
        appMenu.addItem(.separator())
        add("Quit Kit…", action: #selector(quit(_:)), key: "q", to: appMenu, target: self)

        // MARK: - File
        add("Show Clipboard", action: #selector(showClipboard(_:)), to: fileMenu, target: self)
        fileMenu.addItem(.separator())
        add("Close", action: #selector(NSWindow.performClose(_:)), key: "w", to: fileMenu)

        // MARK: - Edit
        add("Undo", action: Selector(("undo:")), key: "z", to: editMenu)
        add("Redo", action: Selector(("redo:")), key: "z", to: editMenu, modifiers: [.command, .shift])
        editMenu.addItem(.separator())
        add("Cut", action: #selector(cutText(_:)), key: "x", to: editMenu, target: self)
        add("Copy", action: #selector(copyText(_:)), key: "c", to: editMenu, target: self)
        add("Paste", action: #selector(NSText.paste(_:)), key: "v", to: editMenu)
        editMenu.addItem(.separator())
        add("Select All", action: #selector(NSText.selectAll(_:)), key: "a", to: editMenu)

        // MARK: - Window
        add("Minimize", action: #selector(NSWindow.performMiniaturize(_:)), key: "m", to: windowMenu)
        windowMenu.addItem(.separator())
        add(
            "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)),
            to: windowMenu, target: NSApp)

        // MARK: - Help
        add("Kit on GitHub", action: #selector(openGitHub(_:)), to: helpMenu, target: self)

        NSApp.mainMenu = mainMenu
        NSApp.servicesMenu = servicesMenu
        NSApp.windowsMenu = windowMenu
        NSApp.helpMenu = helpMenu
    }

    private var editor: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    @objc private func copyText(_ sender: Any?) {
        guard let editor, editor.selectedRange().length > 0 else { return }
        let previousChangeCount = NSPasteboard.general.changeCount
        editor.copy(sender)
        if NSPasteboard.general.changeCount != previousChangeCount {
            Paster.markCurrentPasteboardSelection()
        }
    }

    @objc private func cutText(_ sender: Any?) {
        guard let editor, editor.isEditable, editor.selectedRange().length > 0 else { return }
        copyText(sender)
        editor.deleteBackward(sender)
    }

    @objc private func about(_ sender: Any?) { core?.showSettings(tab: .about) }

    @objc private func checkForUpdates(_ sender: Any?) { core?.checkForUpdates() }

    @objc private func openSettings(_ sender: Any?) { core?.showSettings() }

    @objc private func showClipboard(_ sender: Any?) { core?.togglePalette() }

    @objc private func openGitHub(_ sender: Any?) {
        NSWorkspace.shared.open(Self.repositoryURL)
    }

    @objc private func quit(_ sender: Any?) { core?.requestQuit() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(copyText(_:)):
            return (editor?.selectedRange().length ?? 0) > 0
        case #selector(cutText(_:)):
            return editor?.isEditable == true && (editor?.selectedRange().length ?? 0) > 0
        default:
            return true
        }
    }
}
