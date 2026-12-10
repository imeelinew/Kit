import AppKit

/// Native macOS `NSMenu` presenter for the bottom shelf: renders outside window bounds so menus
/// never clip against the shelf height and automatically inherit system Tahoe Liquid Glass styling.
@MainActor
enum PaletteNativeMenu {
    enum Request {
        case appMenu(anchor: CGPoint?)
        case typeFilter(anchor: CGPoint?)
        case stackActions(ClipboardStack, anchor: CGPoint?)
        case cardActions(ClipboardItem, anchor: CGPoint?)
    }

    static func present(_ request: Request, core: AppCore, vm: PaletteViewModel) {
        guard let panel = core.activePalettePanel,
            panel.isVisible,
            let contentView = panel.glassSurfaceView ?? panel.contentView
        else { return }

        var retainedTargets: [MenuActionTarget] = []
        let locale = core.settings.language.locale
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = panel.effectiveAppearance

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

            let menuWidth = max(180, menu.size.width)
            if let anchor {
                let pt = appKitPoint(fromFlipped: anchor, in: contentView)
                anchorPoint = NSPoint(x: max(8, pt.x - menuWidth), y: pt.y)
            } else {
                anchorPoint = NSPoint(x: max(8, contentView.bounds.width - menuWidth - 16), y: topBarY)
            }

        case .typeFilter(let anchor):
            for filter in ClipboardKindFilter.allCases {
                if filter == .text { menu.addItem(.separator()) }
                let symbol = NSImage(systemSymbolName: filter.symbolName, accessibilityDescription: nil)
                let title = filter.kind?.typeLabel ?? "All Types"
                menu.addItem(makeItem(
                    title: title,
                    checked: vm.kindFilter == filter,
                    image: symbol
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

        case .cardActions(let item, let anchor):
            let canCopy = vm.canCopy(item)
            let canPaste = vm.canPaste && canCopy
            let pasteIcon = Self.pasteTargetIcon(vm.pasteTarget)
            let partialCount = vm.copyableFileCount(for: item).flatMap { count in
                count > 0 && count < item.fileURLs.count ? count : nil
            }

            let pasteTitle: String
            let isVerbatimPaste: Bool
            if let count = partialCount {
                pasteTitle = String(
                    format: AppLocalization.string("Paste %@ Available Files", locale: locale),
                    count.formatted(.number.locale(locale)))
                isVerbatimPaste = true
            } else if let target = vm.pasteTarget {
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
                enabled: canPaste, image: pasteIcon
            ) {
                core.paste(item)
            })
            menu.addItem(makeItem(
                title: "Paste & Keep Window Open",
                keyEquivalent: "\r", modifiers: [.shift],
                enabled: canPaste, image: pasteIcon
            ) {
                core.pasteKeepingWindowOpen(item)
            })

            let copyTitle: String
            let isVerbatimCopy: Bool
            if let count = partialCount {
                copyTitle = String(
                    format: AppLocalization.string("Copy %@ Available Files", locale: locale),
                    count.formatted(.number.locale(locale)))
                isVerbatimCopy = true
            } else {
                copyTitle = "Copy to Clipboard"
                isVerbatimCopy = false
            }
            menu.addItem(makeItem(
                title: copyTitle, verbatim: isVerbatimCopy,
                enabled: canCopy,
                image: NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
            ) {
                core.copyToClipboard(item)
            })

            menu.addItem(.separator())

            menu.addItem(makeItem(
                title: "Quick Look",
                keyEquivalent: "y", modifiers: [.command],
                image: NSImage(systemSymbolName: "eye", accessibilityDescription: nil)
            ) {
                vm.select(item.id, follow: true)
                vm.quickLookOpen = true
            })
            if item.canPinToScreen {
                menu.addItem(makeItem(
                    title: "Pin to Screen",
                    image: NSImage(systemSymbolName: "pin", accessibilityDescription: nil)
                ) {
                    core.pinToScreen(item)
                })
            }
            if item.hasImagePreview {
                menu.addItem(makeItem(
                    title: "Share…",
                    image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
                ) {
                    core.shareImage(item)
                })
            }
            if item.hasImagePreview || item.kind == .file || item.kind == .path {
                menu.addItem(makeItem(
                    title: "Show in Finder",
                    image: NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                ) {
                    core.revealClipboardItem(item)
                })
            }

            menu.addItem(.separator())

            let currentStack = core.clipboardStore.stackID(for: item.id)
            if currentStack == ClipboardStack.favoritesID {
                menu.addItem(makeItem(
                    title: "Remove from Favorites",
                    image: NSImage(systemSymbolName: "star.slash", accessibilityDescription: nil)
                ) {
                    if !core.clipboardStore.removeFromStack(item.id) { NSSound.beep() }
                })
            } else {
                menu.addItem(makeItem(
                    title: "Add to Favorites",
                    image: NSImage(systemSymbolName: "star", accessibilityDescription: nil)
                ) {
                    core.clipboardStore.assign(item.id, to: ClipboardStack.favoritesID)
                })
            }

            let otherStacks = core.clipboardStore.stacks.filter { $0.id != currentStack && !$0.isFavorites }
            if !otherStacks.isEmpty {
                let stackTitle = currentStack == nil ? "Add to Stack" : "Move to Another Stack"
                let stackParent = makeItem(
                    title: stackTitle,
                    image: NSImage(
                        systemSymbolName: currentStack == nil
                            ? "rectangle.stack.badge.plus" : "arrow.left.arrow.right",
                        accessibilityDescription: nil)
                )
                let stackMenu = NSMenu()
                stackMenu.autoenablesItems = false
                stackMenu.appearance = panel.effectiveAppearance
                for stack in otherStacks {
                    stackMenu.addItem(makeItem(
                        title: stack.name, verbatim: true,
                        image: Self.colorDotImage(stack.color.nsColor)
                    ) {
                        core.clipboardStore.assign(item.id, to: stack.id)
                    })
                }
                stackParent.submenu = stackMenu
                menu.addItem(stackParent)
            }

            if let currentStack, currentStack != ClipboardStack.favoritesID {
                menu.addItem(makeItem(
                    title: "Remove from Stack",
                    image: NSImage(systemSymbolName: "rectangle.stack.badge.minus", accessibilityDescription: nil)
                ) {
                    if !core.clipboardStore.removeFromStack(item.id) { NSSound.beep() }
                })
            }

            menu.addItem(.separator())

            menu.addItem(makeItem(
                title: "Delete Entry",
                keyEquivalent: "\u{8}", modifiers: [.control],
                image: NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
            ) {
                vm.deleteEntry(item)
            })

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

        let adjustedAnchor = unclampedAboveScreenBottom(
            anchorPoint, menuHeight: menu.size.height, in: contentView, panel: panel)

        core.performWithNativeMenu {
            _ = withExtendedLifetime(retainedTargets) {
                menu.popUp(positioning: nil, at: adjustedAnchor, in: contentView)
            }
        }

        if panel.isVisible && !vm.isNamingStack {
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
        let screenMinY = (panel.screen ?? NSScreen.main)?.frame.minY ?? 0
        let requiredTopY = screenMinY + menuHeight + 16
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

    private static func pasteTargetIcon(_ target: PasteTarget?) -> NSImage? {
        guard let path = target?.iconPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return IconCache.icon(forFile: path, size: 16)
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
