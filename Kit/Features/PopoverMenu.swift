import AppKit

/// Native macOS `NSMenu` presenter for the bottom shelf: renders outside window bounds so menus
/// never clip against the shelf height and automatically inherit system Tahoe Liquid Glass styling.
@MainActor
enum PaletteNativeMenu {
    enum Request {
        case appMenu(anchor: CGPoint?)
        case typeFilter(anchor: CGPoint?)
        case stackActions(ClipboardStack, anchor: CGPoint?)
        case stackColorPicker(
            current: ClipboardStackColor, anchor: CGPoint?,
            onPick: @MainActor (ClipboardStackColor) -> Void)
        case cardActions(ClipboardItem, anchor: CGPoint?)
        case batchCardActions([ClipboardItem], anchor: CGPoint?)
    }

    static func present(_ request: Request, core: AppCore, vm: PaletteViewModel) {
        guard let panel = core.activePalettePanel,
            panel.isVisible,
            let contentView = panel.glassSurfaceView ?? panel.contentView
        else { return }

        var retainedTargets: [AnyObject] = []
        let locale = core.settings.language.locale
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = panel.effectiveAppearance
        menu.font = .menuFont(ofSize: 13)

        func makeItem(
            title: String,
            verbatim: Bool = false,
            keyEquivalent: String = "",
            modifiers: NSEvent.ModifierFlags = [.command],
            enabled: Bool = true,
            checked: Bool = false,
            image: NSImage? = nil,
            action: (@MainActor () -> Void)? = nil
        ) -> NSMenuItem {
            let localized = verbatim ? title : AppLocalization.string(title, locale: locale)
            let item = NSMenuItem(
                title: localized,
                action: action == nil ? nil : #selector(MenuActionTarget.invoke(_:)),
                keyEquivalent: keyEquivalent)
            if !keyEquivalent.isEmpty {
                item.keyEquivalentModifierMask = modifiers
            }
            item.isEnabled = enabled
            item.state = checked ? .on : .off
            if let image {
                item.image = image
                if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
            } else if #available(macOS 27.0, *) {
                item.preferredImageVisibility = .hidden
            }
            if let action {
                let target = MenuActionTarget(action)
                retainedTargets.append(target)
                item.target = target
            }
            return item
        }

        let anchorPoint: NSPoint
        let topBarY = contentView.bounds.height - Theme.Size.headerPadding - Theme.Size.headerHeight - 4

        switch request {
        case .appMenu(let anchor):
            // Matches native macOS / Paste `···` menu: clean typography, shortcuts, submenus, no icon clutter.
            menu.addItem(makeItem(title: "About Kit") {
                core.showAbout()
            })
            menu.addItem(.separator())
            menu.addItem(makeItem(title: "Settings…", keyEquivalent: ",") {
                core.showSettings()
            })
            menu.addItem(makeItem(
                title: "Check for Updates",
                enabled: core.updateService.canCheckForUpdates
            ) {
                core.checkForUpdates()
            })
            menu.addItem(.separator())
            if core.isClipboardPaused {
                menu.addItem(makeItem(title: "Resume Kit") {
                    core.resumeClipboard()
                })
            } else {
                let pauseParent = makeItem(title: "Pause Kit")
                let pauseMenu = NSMenu()
                pauseMenu.autoenablesItems = false
                pauseMenu.appearance = panel.effectiveAppearance
                pauseMenu.addItem(makeItem(title: "Pause") {
                    core.pauseClipboard(until: nil)
                })
                pauseMenu.addItem(.separator())
                let durations: [(String, TimeInterval)] = [
                    ("For 15 Minutes", 15 * 60),
                    ("For 30 Minutes", 30 * 60),
                    ("For 1 Hour", 60 * 60),
                    ("For 3 Hours", 3 * 60 * 60),
                    ("For 8 Hours", 8 * 60 * 60),
                ]
                for (label, seconds) in durations {
                    pauseMenu.addItem(makeItem(title: label) {
                        core.pauseClipboard(until: Date().addingTimeInterval(seconds))
                    })
                }
                pauseParent.submenu = pauseMenu
                menu.addItem(pauseParent)
            }
            menu.addItem(makeItem(title: "Quit Kit…", keyEquivalent: "q") {
                core.requestQuit()
            })

            let isChinese = AppLocalization.string("About Kit", locale: locale) == "关于 Kit"
            let menuWidth: CGFloat = isChinese ? 142 : 186
            if let anchor {
                let pt = appKitPoint(fromFlipped: anchor, in: contentView)
                anchorPoint = NSPoint(x: max(8, pt.x - menuWidth), y: pt.y)
            } else {
                anchorPoint = NSPoint(x: max(8, contentView.bounds.width - menuWidth - 16), y: topBarY)
            }

        case .typeFilter(let anchor):
            for filter in ClipboardKindFilter.allCases {
                if filter == .text { menu.addItem(.separator()) }
                let title = filter.kind?.typeLabel ?? "All Types"
                menu.addItem(makeItem(
                    title: title,
                    checked: vm.kindFilter == filter,
                    image: Self.menuSymbol(filter.symbolName)
                ) {
                    vm.selectKindFilter(filter)
                })
            }
            if let anchor {
                anchorPoint = appKitPoint(fromFlipped: anchor, in: contentView)
            } else {
                anchorPoint = NSPoint(x: contentView.bounds.midX - 120, y: topBarY)
            }

        case .stackActions(let stack, let anchor):
            guard !stack.isFavorites else { return }
            menu.addItem(makeItem(title: "Rename…") {
                vm.beginRename(stack)
            })
            let colorParent = makeItem(title: "Color")
            let colorMenu = NSMenu()
            colorMenu.autoenablesItems = false
            colorMenu.appearance = panel.effectiveAppearance
            for color in ClipboardStackColor.allCases {
                colorMenu.addItem(makeItem(
                    title: color.title,
                    checked: stack.color == color,
                    image: Self.colorDotImage(color.nsColor)
                ) {
                    _ = core.clipboardStore.setStackColor(stack.id, color: color)
                })
            }
            colorParent.submenu = colorMenu
            menu.addItem(colorParent)
            menu.addItem(.separator())
            menu.addItem(makeItem(title: "Delete Stack…") {
                vm.confirmDeleteStack(stack)
            })

            if let anchor {
                anchorPoint = appKitPoint(fromFlipped: anchor, in: contentView)
            } else {
                anchorPoint = NSPoint(x: contentView.bounds.midX, y: topBarY)
            }

        case .stackColorPicker(let current, let anchor, let onPick):
            for color in ClipboardStackColor.allCases {
                menu.addItem(makeItem(
                    title: color.title,
                    checked: current == color,
                    image: Self.colorDotImage(color.nsColor)
                ) {
                    onPick(color)
                })
            }
            if let anchor {
                anchorPoint = appKitPoint(fromFlipped: anchor, in: contentView)
            } else {
                anchorPoint = NSPoint(x: contentView.bounds.midX, y: topBarY)
            }

        case .cardActions(let item, let anchor):
            let canCopy = vm.canCopy(item)
            let canPaste = vm.canPaste && canCopy

            let pasteTitle: String
            let isVerbatimPaste: Bool
            if let target = vm.pasteTarget {
                pasteTitle = String(
                    format: AppLocalization.string("Paste to %@", locale: locale), target.name)
                isVerbatimPaste = true
            } else {
                pasteTitle = "Paste"
                isVerbatimPaste = false
            }

            menu.addItem(makeItem(
                title: pasteTitle, verbatim: isVerbatimPaste,
                keyEquivalent: "\r", modifiers: [],
                enabled: canPaste
            ) {
                core.paste(item)
            })
            menu.addItem(makeItem(
                title: "Paste & Keep Window Open",
                keyEquivalent: "\r", modifiers: [.shift],
                enabled: canPaste
            ) {
                core.pasteKeepingWindowOpen(item)
            })

            let copyShortcut = KitShortcut.copyToClipboard.shortcut
            menu.addItem(makeItem(
                title: "Copy",
                keyEquivalent: copyShortcut?.menuKeyEquivalent ?? "",
                modifiers: copyShortcut?.modifierFlags ?? [],
                enabled: canCopy
            ) {
                core.copyToClipboard(item)
            })

            menu.addItem(.separator())

            let deleteShortcut = KitShortcut.deleteEntry.shortcut
            menu.addItem(makeItem(
                title: "Delete",
                keyEquivalent: deleteShortcut?.menuKeyEquivalent ?? "",
                modifiers: deleteShortcut?.modifierFlags ?? []
            ) {
                vm.deleteEntry(item)
            })

            menu.addItem(.separator())

            let favoriteShortcut = KitShortcut.toggleFavorite.shortcut
            let currentStack = core.clipboardStore.stackID(for: item.id)
            if currentStack == ClipboardStack.favoritesID {
                menu.addItem(makeItem(
                    title: "Remove from Favorites",
                    keyEquivalent: favoriteShortcut?.menuKeyEquivalent ?? "",
                    modifiers: favoriteShortcut?.modifierFlags ?? []
                ) {
                    vm.removeItemFromStack(item)
                })
            } else {
                menu.addItem(makeItem(
                    title: "Add to Favorites",
                    keyEquivalent: favoriteShortcut?.menuKeyEquivalent ?? "",
                    modifiers: favoriteShortcut?.modifierFlags ?? []
                ) {
                    vm.assignItem(item, to: ClipboardStack.favoritesID)
                })
            }

            let otherStacks = core.clipboardStore.stacks.filter { $0.id != currentStack && !$0.isFavorites }
            if !otherStacks.isEmpty {
                let stackTitle = currentStack == nil ? "Add to Stack" : "Move to Another Stack"
                let stackParent = makeItem(title: stackTitle)
                let stackMenu = NSMenu()
                stackMenu.autoenablesItems = false
                stackMenu.appearance = panel.effectiveAppearance
                stackMenu.font = .menuFont(ofSize: 13)
                for stack in otherStacks {
                    stackMenu.addItem(makeItem(
                        title: stack.name, verbatim: true,
                        image: Self.colorDotImage(stack.color.nsColor)
                    ) {
                        vm.assignItem(item, to: stack.id)
                    })
                }
                stackParent.submenu = stackMenu
                menu.addItem(stackParent)
            }

            if let currentStack, currentStack != ClipboardStack.favoritesID {
                menu.addItem(makeItem(title: "Remove from Stack") {
                    vm.removeItemFromStack(item)
                })
            }

            menu.addItem(.separator())

            let quickLookShortcut = KitShortcut.quickLook.shortcut
            menu.addItem(makeItem(
                title: "Preview",
                keyEquivalent: quickLookShortcut?.menuKeyEquivalent ?? "",
                modifiers: quickLookShortcut?.modifierFlags ?? []
            ) {
                vm.select(item.id, follow: true)
                vm.quickLookOpen = true
            })
            if item.canPinToScreen {
                let pinShortcut = KitShortcut.pinToScreen.shortcut
                menu.addItem(makeItem(
                    title: "Float",
                    keyEquivalent: pinShortcut?.menuKeyEquivalent ?? "",
                    modifiers: pinShortcut?.modifierFlags ?? []
                ) {
                    core.pinToScreen(item)
                })
            }
            if let shareItems = Self.shareableItems(for: [item], store: core.clipboardStore),
                let shareSubmenu = Self.makeShareSubmenu(
                    for: shareItems, appearance: panel.effectiveAppearance,
                    core: core, retainedTargets: &retainedTargets)
            {
                let shareParent = makeItem(title: "Share")
                shareParent.submenu = shareSubmenu
                menu.addItem(shareParent)
            }

            if let anchor {
                anchorPoint = appKitPoint(fromFlipped: anchor, in: contentView)
            } else if !vm.selectedCardFrame.isEmpty {
                anchorPoint = appKitPoint(
                    fromFlipped: CGPoint(x: vm.selectedCardFrame.midX, y: vm.selectedCardFrame.minY + 24),
                    in: contentView)
            } else {
                anchorPoint = NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
            }

        case .batchCardActions(let items, let anchor):
            let count = Int64(items.count)
            let canCopy = items.contains { vm.canCopy($0) }
            let canPaste = vm.canPaste && canCopy

            let pasteTitle: String
            if let target = vm.pasteTarget {
                pasteTitle = String(
                    format: AppLocalization.string("Paste %lld Items to %@", locale: locale),
                    count, target.name)
            } else {
                pasteTitle = String(
                    format: AppLocalization.string("Paste %lld Items", locale: locale),
                    count)
            }

            menu.addItem(makeItem(
                title: pasteTitle, verbatim: true,
                keyEquivalent: "\r", modifiers: [],
                enabled: canPaste
            ) {
                vm.pasteItems(items, keepingOpen: false)
            })
            menu.addItem(makeItem(
                title: "Paste & Keep Window Open",
                keyEquivalent: "\r", modifiers: [.shift],
                enabled: canPaste
            ) {
                vm.pasteItems(items, keepingOpen: true)
            })

            let copyShortcut = KitShortcut.copyToClipboard.shortcut
            let copyTitle = String(
                format: AppLocalization.string("Copy %lld Items", locale: locale),
                count)
            menu.addItem(makeItem(
                title: copyTitle, verbatim: true,
                keyEquivalent: copyShortcut?.menuKeyEquivalent ?? "",
                modifiers: copyShortcut?.modifierFlags ?? [],
                enabled: canCopy
            ) {
                vm.copyItems(items)
            })

            menu.addItem(.separator())

            let deleteShortcut = KitShortcut.deleteEntry.shortcut
            let deleteTitle = String(
                format: AppLocalization.string("Delete %lld Entries", locale: locale),
                count)
            menu.addItem(makeItem(
                title: deleteTitle, verbatim: true,
                keyEquivalent: deleteShortcut?.menuKeyEquivalent ?? "",
                modifiers: deleteShortcut?.modifierFlags ?? []
            ) {
                vm.deleteEntries(items)
            })

            menu.addItem(.separator())

            let favoriteShortcut = KitShortcut.toggleFavorite.shortcut
            let allFavorited = items.allSatisfy {
                core.clipboardStore.stackID(for: $0.id) == ClipboardStack.favoritesID
            }
            if allFavorited {
                let title = String(
                    format: AppLocalization.string("Remove %lld Items from Favorites", locale: locale),
                    count)
                menu.addItem(makeItem(
                    title: title, verbatim: true,
                    keyEquivalent: favoriteShortcut?.menuKeyEquivalent ?? "",
                    modifiers: favoriteShortcut?.modifierFlags ?? []
                ) {
                    vm.removeItemsFromStack(items)
                })
            } else {
                let title = String(
                    format: AppLocalization.string("Add %lld Items to Favorites", locale: locale),
                    count)
                menu.addItem(makeItem(
                    title: title, verbatim: true,
                    keyEquivalent: favoriteShortcut?.menuKeyEquivalent ?? "",
                    modifiers: favoriteShortcut?.modifierFlags ?? []
                ) {
                    vm.assignItems(items, to: ClipboardStack.favoritesID)
                })
            }

            let commonStackID: ClipboardStack.ID? = {
                let stackIDs = Set(items.compactMap { core.clipboardStore.stackID(for: $0.id) })
                return stackIDs.count == 1 && items.allSatisfy({ core.clipboardStore.stackID(for: $0.id) != nil })
                    ? stackIDs.first : nil
            }()
            let otherStacks = core.clipboardStore.stacks.filter { $0.id != commonStackID && !$0.isFavorites }
            if !otherStacks.isEmpty {
                let stackTitle = String(
                    format: AppLocalization.string(
                        commonStackID == nil ? "Add %lld Items to Stack" : "Move %lld Items to Another Stack",
                        locale: locale),
                    count)
                let stackParent = makeItem(title: stackTitle, verbatim: true)
                let stackMenu = NSMenu()
                stackMenu.autoenablesItems = false
                stackMenu.appearance = panel.effectiveAppearance
                stackMenu.font = .menuFont(ofSize: 13)
                for stack in otherStacks {
                    stackMenu.addItem(makeItem(
                        title: stack.name, verbatim: true,
                        image: Self.colorDotImage(stack.color.nsColor)
                    ) {
                        vm.assignItems(items, to: stack.id)
                    })
                }
                stackParent.submenu = stackMenu
                menu.addItem(stackParent)
            }

            let anyInCustomStack = items.contains {
                if let sid = core.clipboardStore.stackID(for: $0.id), sid != ClipboardStack.favoritesID {
                    return true
                }
                return false
            }
            if anyInCustomStack {
                let title = String(
                    format: AppLocalization.string("Remove %lld Items from Stack", locale: locale),
                    count)
                menu.addItem(makeItem(title: title, verbatim: true) {
                    vm.removeItemsFromStack(items)
                })
            }

            if let shareItems = Self.shareableItems(for: items, store: core.clipboardStore),
                let shareSubmenu = Self.makeShareSubmenu(
                    for: shareItems, appearance: panel.effectiveAppearance,
                    core: core, retainedTargets: &retainedTargets)
            {
                menu.addItem(.separator())
                let shareParent = makeItem(title: "Share")
                shareParent.submenu = shareSubmenu
                menu.addItem(shareParent)
            }

            if let anchor {
                anchorPoint = appKitPoint(fromFlipped: anchor, in: contentView)
            } else if !vm.selectedCardFrame.isEmpty {
                anchorPoint = appKitPoint(
                    fromFlipped: CGPoint(x: vm.selectedCardFrame.midX, y: vm.selectedCardFrame.minY + 24),
                    in: contentView)
            } else {
                anchorPoint = NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
            }
        }

        // Only raise card context menus (tall menus opened near screen bottom) so top-bar
        // dropdowns stay cleanly anchored below their trigger pills without overlapping them.
        // Avoid calling `menu.size` synchronously before `popUp` to prevent Tahoe double-layout lag.
        let adjustedAnchor: NSPoint
        switch request {
        case .cardActions, .batchCardActions:
            let nonSeparatorCount = menu.items.filter { !$0.isSeparatorItem }.count
            let separatorCount = menu.items.count - nonSeparatorCount
            let estimatedHeight = CGFloat(nonSeparatorCount) * 34 + CGFloat(separatorCount) * 14 + 36
            adjustedAnchor = unclampedAboveScreenBottom(
                anchorPoint, menuHeight: estimatedHeight, in: contentView, panel: panel)
        default:
            adjustedAnchor = anchorPoint
        }

        core.performWithNativeMenu {
            _ = withExtendedLifetime(retainedTargets) {
                menu.popUp(positioning: nil, at: adjustedAnchor, in: contentView)
            }
        }

        if panel.isVisible {
            panel.makeKey()
        }
    }

    /// Ensures the full native menu fits vertically above the bottom screen edge so right-clicking
    /// the upper half of a bottom-shelf card never squishes the menu into a folded scroll list.
    private static func unclampedAboveScreenBottom(
        _ point: NSPoint, menuHeight: CGFloat, in view: NSView, panel: NSPanel
    ) -> NSPoint {
        guard menuHeight > 0 else { return point }
        let inWindow = view.convert(point, to: nil)
        let inScreen = panel.convertPoint(toScreen: inWindow)
        let screen = panel.screen ?? NSScreen.main
        let screenMinY = screen?.frame.minY ?? 0
        let screenMaxY = (screen?.visibleFrame.maxY ?? (screenMinY + 900)) - 16
        let requiredTopY = min(screenMaxY, screenMinY + menuHeight + 24)
        guard inScreen.y < requiredTopY else { return point }
        let raisedScreen = NSPoint(x: inScreen.x, y: requiredTopY)
        let raisedWindow = panel.convertPoint(fromScreen: raisedScreen)
        return view.convert(raisedWindow, from: nil)
    }

    private static func appKitPoint(fromFlipped point: CGPoint, in view: NSView) -> NSPoint {
        let y = view.isFlipped ? point.y : view.bounds.height - point.y
        return NSPoint(
            x: min(max(8, point.x), max(8, view.bounds.width - 8)),
            y: min(max(8, y), max(8, view.bounds.height - 8)))
    }

    private static let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)

    private static func menuSymbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)
    }

    private static func shareableItems(for items: [ClipboardItem], store: ClipboardStore) -> [Any]? {
        var result: [Any] = []
        for item in items {
            if item.hasImagePreview {
                if let url = store.imageURL(for: item),
                    FileManager.default.fileExists(atPath: url.path)
                {
                    result.append(url as NSURL)
                }
            } else if item.kind == .link,
                let raw = item.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                let url = URL(string: raw), url.scheme != nil
            {
                result.append(url as NSURL)
            } else if let text = item.text, !text.isEmpty {
                result.append(text as NSString)
            }
        }
        return result.isEmpty ? nil : result
    }

    private static func makeShareSubmenu(
        for shareItems: [Any],
        appearance: NSAppearance,
        core: AppCore,
        retainedTargets: inout [AnyObject]
    ) -> NSMenu? {
        let services = NSSharingService.sharingServices(forItems: shareItems)
        guard !services.isEmpty else { return nil }
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        submenu.appearance = appearance
        submenu.font = .menuFont(ofSize: 13)
        for service in services {
            let menuItem = NSMenuItem(
                title: service.menuItemTitle,
                action: #selector(MenuActionTarget.invoke(_:)),
                keyEquivalent: "")
            let icon = (service.image.copy() as? NSImage) ?? service.image
            icon.size = NSSize(width: 16, height: 16)
            menuItem.image = icon
            if #available(macOS 27.0, *) { menuItem.preferredImageVisibility = .visible }
            let target = MenuActionTarget {
                core.performSharingService(service, items: shareItems)
            }
            retainedTargets.append(target)
            menuItem.target = target
            submenu.addItem(menuItem)
        }
        return submenu
    }

    private static func colorDotImage(_ color: NSColor) -> NSImage {
        let size = NSSize(width: 12, height: 12)
        let image = NSImage(size: size, flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

@MainActor
private final class MenuActionTarget: NSObject {
    private let handler: @MainActor () -> Void

    init(_ handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }

    @objc func invoke(_ sender: Any?) {
        handler()
    }
}
