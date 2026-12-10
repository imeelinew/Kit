import AppKit
import SwiftUI

@MainActor
final class PaletteWindowController: NSObject, NSWindowDelegate {
    private unowned let core: AppCore
    private var panel: PalettePanel?
    private var detachedContentView: NSView?
    private var presentationTask: Task<Void, Never>?
    private var presentationID = UUID()
    private(set) var isPresenting = false
    private(set) var isDismissing = false
    private var hiding = false
    private var modalAlertDepth = 0
    var isTrackingNativeMenu = false
    private var sharePicker: NSSharingServicePicker?
    private var sharePickerFileAccess: FileAccessLease?
    // Keep security scopes open after the picker hands the file to a service
    private var activeShareFileAccess: [NSSharingService: FileAccessLease] = [:]
    private(set) var previousApp: NSRunningApplication?
    private var previousTextField: TextFieldPasteTarget?

    init(core: AppCore) {
        self.core = core
        super.init()
    }

    var isVisible: Bool { (panel?.isVisible ?? false) && !isDismissing }
    var activePanel: PalettePanel? { panel }

    var pasteTargetApp: NSRunningApplication? {
        guard let previousApp, !previousApp.isTerminated else { return nil }
        return previousApp
    }

    var pasteTargetTextField: TextFieldPasteTarget? {
        guard let previousTextField, previousTextField.isAvailable else { return nil }
        return previousTextField
    }

    /// Build the hosting tree while the app is idle, before the first shortcut.
    func prewarm() {
        guard !isVisible, !isPresenting else { return }
        // Register preview fonts while idle instead of on the first shortcut
        _ = ClipboardPreviewFont.regular(
            ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize)
        if let path = PasteTarget(app: NSWorkspace.shared.frontmostApplication)?.iconPath {
            _ = IconCache.icon(forFile: path)
        }
        let panel = ensurePanel()
        // Initialize the backing surface without activating or displaying the panel
        panel.alphaValue = 0
        panel.orderFront(nil)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        panel.orderOut(nil)
    }

    func show() {
        guard !isPresenting else { return }

        let frontmost = NSWorkspace.shared.frontmostApplication
        previousTextField = frontmost?.processIdentifier == NSRunningApplication.current.processIdentifier
            ? TextFieldPasteTarget(window: NSApp.keyWindow) : nil
        previousApp = frontmost.flatMap { app in
            app.processIdentifier != NSRunningApplication.current.processIdentifier
                && !app.isTerminated ? app : nil
        }
        let target = PasteTarget(app: previousTextField != nil ? .current : previousApp)
        core.palette.pasteTarget = target
        if let path = target?.iconPath {
            _ = IconCache.icon(forFile: path)
        }

        let panel = ensurePanel()
        isDismissing = false
        panel.ignoresMouseEvents = false
        let request = UUID()
        presentationID = request
        isPresenting = true
        presentationTask = Task { [weak self, weak panel] in
            guard let self, let panel else { return }
            await core.palette.prepare()
            guard !Task.isCancelled, presentationID == request else { return }
            guard let finalFrame = positionedFrame() else {
                hide(restoreFocus: false)
                return
            }
            panel.beginPresentation()
            if let detachedContentView {
                panel.contentView = detachedContentView
                self.detachedContentView = nil
            }
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if reduceMotion {
                panel.setFrame(finalFrame, display: false)
                panel.alphaValue = 1
                panel.contentView?.layoutSubtreeIfNeeded()
                panel.displayIfNeeded()
                panel.makeKeyAndOrderFront(nil)
                panel.orderFrontRegardless()
            } else {
                let startFrame = finalFrame.offsetBy(dx: 0, dy: -64)
                panel.setFrame(startFrame, display: false)
                panel.alphaValue = 0
                // Commit the complete selection, cards and top bar while still offscreen.
                panel.contentView?.layoutSubtreeIfNeeded()
                panel.displayIfNeeded()
                panel.makeKeyAndOrderFront(nil)
                panel.orderFrontRegardless()
                // Run on the next turn so WindowServer commits startFrame before animating upward.
                DispatchQueue.main.async { [weak self, weak panel] in
                    guard let self, self.presentationID == request, let panel, panel.isVisible else { return }
                    NSAnimationContext.runAnimationGroup({ context in
                        context.duration = 0.24
                        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                        panel.animator().setFrame(finalFrame, display: true)
                        panel.animator().alphaValue = 1
                    }, completionHandler: { [weak self, weak panel] in
                        MainActor.assumeIsolated {
                            guard let self, self.presentationID == request, let panel, panel.isVisible else { return }
                            if panel.frame != finalFrame {
                                panel.setFrame(finalFrame, display: true)
                            }
                            panel.alphaValue = 1
                        }
                    })
                }
            }
            NotificationCenter.default.post(name: ImageThumbnail.fileDidChange, object: nil)
            isPresenting = false
            presentationTask = nil
            DispatchQueue.main.async { [weak self, weak panel] in
                guard let self, presentationID == request,
                    let panel, panel.isVisible, !panel.isKeyWindow
                else { return }
                panel.makeKeyAndOrderFront(nil)
                if !panel.isKeyWindow {
                    NSApp.activate(ignoringOtherApps: true)
                    panel.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    func hide(restoreFocus: Bool) {
        if hiding || isDismissing { return }
        hiding = true
        defer { hiding = false }
        let request = UUID()
        presentationID = request
        presentationTask?.cancel()
        presentationTask = nil
        isPresenting = false
        sharePicker?.close()
        core.palette.imageQuickLookOpen = false
        core.palette.quickLookOpen = false
        ImageQuickLook.close(immediately: true)

        if restoreFocus { restorePreviousFocus() }

        guard let panel, panel.isVisible,
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else {
            finishHideTeardown(panel: panel, request: request)
            return
        }

        isDismissing = true
        panel.ignoresMouseEvents = true
        let endFrame = panel.frame.offsetBy(dx: 0, dy: -64)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0, 0.67, 0)
            panel.animator().setFrame(endFrame, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak panel] in
            MainActor.assumeIsolated {
                guard let self, self.presentationID == request else { return }
                self.finishHideTeardown(panel: panel, request: request)
            }
        })
    }

    private func finishHideTeardown(panel: PalettePanel?, request: UUID) {
        isDismissing = false
        panel?.ignoresMouseEvents = false
        // AppKit can redraw the parent while a popover closes or restores focus. Mask it
        // before any teardown, and keep it masked until show() has prepared the next frame.
        panel?.alphaValue = 0
        if let panel, panel.isVisible {
            panel.orderOut(nil)
        }
        // A popover can defer the window's removal from the compositor after orderOut
        // returns. Never render the reset into that window's still-live backing surface.
        if let contentView = panel?.contentView {
            detachedContentView = contentView
            panel?.contentView = nil
        }
        core.palette.prepareForNextPresentation()
        // Release preview view state and text storage in a tree with no window to redraw.
        detachedContentView?.layoutSubtreeIfNeeded()
        ClipboardPreviewPayload.purgeSessionCaches()
        // Let orderOut and popover teardown finish before reattaching the empty hidden tree
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel,
                self.presentationID == request, !self.isVisible, !self.isPresenting, !self.isDismissing,
                let contentView = self.detachedContentView
            else { return }
            panel.contentView = contentView
            self.detachedContentView = nil
            contentView.layoutSubtreeIfNeeded()
        }
    }

    private func restorePreviousFocus() {
        if let previousTextField {
            previousTextField.restoreEditing(activateWindow: true)
        } else {
            previousApp?.activate()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard isVisible, !hiding, !isDismissing, modalAlertDepth == 0, !isTrackingNativeMenu, sharePicker == nil else {
            return
        }
        // Keep the shelf open when focus moves into a child Quick Look popover.
        if let panel, let keyWindow = NSApp.keyWindow,
            panel.childWindows?.contains(where: { $0 === keyWindow }) == true
        {
            return
        }
        core.hidePalette(restoreFocus: false)
    }

    func showImageSharePicker(for url: NSURL, fileAccess: FileAccessLease? = nil) {
        guard let panel, panel.isVisible, let view = panel.contentView else { return }
        sharePicker?.close()
        let picker = NSSharingServicePicker(items: [url])
        picker.delegate = self
        sharePickerFileAccess = fileAccess
        sharePicker = picker
        let anchor = NSRect(
            x: view.bounds.midX,
            y: view.isFlipped ? Theme.Size.headerHeight : view.bounds.maxY - Theme.Size.headerHeight,
            width: 1, height: 1)
        picker.show(relativeTo: anchor, of: view, preferredEdge: view.isFlipped ? .minY : .maxY)
    }

    /// The delete confirmation takes key focus. Keep the palette up until that alert closes.
    func runModalAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
        modalAlertDepth += 1
        let response = alert.runModal()
        modalAlertDepth = max(0, modalAlertDepth - 1)
        if let panel, panel.isVisible, !hiding {
            panel.makeKeyAndOrderFront(nil)
        }
        return response
    }

    func runFileAccessPanel(_ panel: NSOpenPanel) -> NSApplication.ModalResponse {
        modalAlertDepth += 1
        defer {
            modalAlertDepth = max(0, modalAlertDepth - 1)
            if let palettePanel = self.panel,
                palettePanel.isVisible, !hiding
            {
                palettePanel.makeKeyAndOrderFront(nil)
            }
        }
        return panel.runModal()
    }

    private func ensurePanel() -> PalettePanel {
        if let panel { return panel }
        let root = RootPaletteView(vm: core.palette, store: core.clipboardStore, settings: core.settings)
        let panel = PalettePanel(rootView: root)
        panel.delegate = self
        panel.paletteViewModel = core.palette
        panel.onPlacementChanged = { [weak self] placement in
            self?.core.settings.palettePlacement = placement
        }
        self.panel = panel
        return panel
    }

    private func positionedFrame() -> NSRect? {
        guard let screen = targetScreen() else { return nil }
        return PaletteSnapGeometry(
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        ).shelfFrame
    }

    private func targetScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }
}

extension PaletteWindowController: @preconcurrency NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    func sharingServicePicker(
        _ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService
    ) -> (any NSSharingServiceDelegate)? { self }

    func sharingServicePicker(
        _ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?
    ) {
        guard sharePicker === sharingServicePicker else { return }
        if let service, let access = sharePickerFileAccess {
            activeShareFileAccess[service] = access
        }
        sharePickerFileAccess = nil
        sharePicker = nil
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        activeShareFileAccess[sharingService] = nil
    }

    func sharingService(
        _ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error
    ) {
        activeShareFileAccess[sharingService] = nil
    }
}
