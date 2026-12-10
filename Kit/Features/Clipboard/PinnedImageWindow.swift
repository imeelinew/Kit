import AppKit
import SwiftUI

/// Owns pinned-content panels independently from the clipboard palette. Each clipboard item gets
/// at most one panel; pinning it again brings the existing panel forward. Panels follow regular
/// Spaces and hide on exclusive fullscreen Spaces.
@MainActor
final class PinnedWindowController: NSObject, NSWindowDelegate {
    private unowned let core: AppCore
    private var panels: [ClipboardItem.ID: PinnedImagePanel] = [:]
    private var hiddenForFullscreen: Set<ClipboardItem.ID> = []
    private var spaceObservers: [NotificationToken] = []
    private var fullscreenSyncTask: Task<Void, Never>?
    private var observesExclusiveFullScreen = false
    private var titleObserver: ObservationToken?

    init(core: AppCore) {
        self.core = core
    }

    func contains(_ itemID: ClipboardItem.ID) -> Bool {
        guard let panel = panels[itemID] else { return false }
        return !panel.isClosing
    }

    func reveal(_ itemID: ClipboardItem.ID) {
        guard let panel = panels[itemID], !panel.isClosing else { return }
        reveal(panel, itemID: itemID, pulse: true)
    }

    func showImage(
        itemID: ClipboardItem.ID,
        title: String,
        image: NSImage,
        sourceRect: CGRect? = nil
    ) {
        let screen = targetScreen()
        let visibleFrame = screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1_280, height: 800)
        let backingScale = screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let probe = PinnedImageGeometry(
            pixelSize: image.size,
            backingScale: backingScale,
            visibleFrame: visibleFrame
        )
        let center = cascadedCenter(for: probe.baseSize, in: visibleFrame)
        let geometry = PinnedImageGeometry(
            pixelSize: image.size,
            backingScale: backingScale,
            visibleFrame: visibleFrame,
            center: center
        )
        let panel = makePanel(title: title, frame: geometry.frame)
        panel.geometry = geometry
        panel.contentAspectRatio = geometry.baseSize
        let onClose = closeAction(for: itemID)
        panel.onClose = onClose

        install(
            PinnedImageContent(
                image: image,
                onClose: onClose
            ),
            in: panel
        )
        present(panel, itemID: itemID, finalFrame: geometry.frame, sourceRect: sourceRect)
    }

    func showText(item: ClipboardItem, text: String, sourceRect: CGRect? = nil) {
        let settings = core.settings
        let locale = settings.language.locale
        let visibleFrame = targetVisibleFrame()
        let terminalText = ClipboardTextClassifier.preservesTerminalLayout(for: item, text: text)
            ? TerminalTextLayout(text) : nil
        let baseFrame = PinnedTextContent.initialFrame(
            text: text, kind: item.kind, terminalText: terminalText, visibleFrame: visibleFrame)
        let center = cascadedCenter(for: baseFrame.size, in: visibleFrame)
        let finalFrame = CGRect(
            x: (center.x - baseFrame.width / 2).rounded(),
            y: (center.y - baseFrame.height / 2).rounded(),
            width: baseFrame.width,
            height: baseFrame.height)
        let panel = makePanel(title: item.displayTitle(locale: locale), frame: finalFrame)
        let onClose = closeAction(for: item.id)
        panel.onClose = onClose
        install(PinnedTextContent(text: text, kind: item.kind, terminalText: terminalText,
                                  settings: settings, onClose: onClose), in: panel)
        present(panel, itemID: item.id, finalFrame: finalFrame, sourceRect: sourceRect)
    }

    var imageDecodeMaxPixel: CGFloat {
        NSScreen.screens.reduce(CGFloat(1_600)) { result, candidate in
            max(
                result,
                max(candidate.visibleFrame.width, candidate.visibleFrame.height)
                    * candidate.backingScaleFactor
            )
        }
    }

    private func activate(_ panel: PinnedImagePanel) {
        // Trackpad gesture events are delivered to the active application. The clipboard palette
        // is intentionally non-activating. Pinned windows need mouse gestures and key events.
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [weak panel] in
            guard let panel, panel.isVisible, !panel.isClosing, !panel.isKeyWindow else { return }
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    /// Bring an existing panel forward unless its display is in exclusive fullscreen.
    private func reveal(_ panel: PinnedImagePanel, itemID: ClipboardItem.ID, pulse: Bool = false) {
        panel.fitToScreen()
        if hidesForExclusiveFullScreen(panel) {
            hideForFullscreen(itemID, panel)
            return
        }
        hiddenForFullscreen.remove(itemID)
        activate(panel)
        if pulse {
            pulseAttention(panel)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? PinnedImagePanel,
            let itemID = itemID(for: panel)
        else { return }
        panels.removeValue(forKey: itemID)
        hiddenForFullscreen.remove(itemID)
    }

    private func close(_ itemID: ClipboardItem.ID) {
        hiddenForFullscreen.remove(itemID)
        guard let panel = panels.removeValue(forKey: itemID), !panel.isClosing else { return }
        panel.isClosing = true
        panel.ignoresMouseEvents = true

        guard panel.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.close()
            return
        }

        let startFrame = panel.frame
        let closeTiming = CAMediaTimingFunction(controlPoints: 0.4, 0, 1, 1)
        if panel.geometry != nil {
            panel.minSize = NSSize(width: 1, height: 1)
            let scale: CGFloat = 0.88
            let endSize = CGSize(
                width: max(1, (startFrame.width * scale).rounded()),
                height: max(1, (startFrame.height * scale).rounded()))
            let endFrame = CGRect(
                x: (startFrame.midX - endSize.width / 2).rounded(),
                y: (startFrame.midY - endSize.height / 2 - 14).rounded(),
                width: endSize.width,
                height: endSize.height)
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.17
                context.timingFunction = closeTiming
                panel.animator().setFrame(endFrame, display: true)
                panel.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    panel.close()
                }
            })
        } else {
            let endOrigin = CGPoint(x: startFrame.minX, y: startFrame.minY - 16)
            if let layer = panel.contentView?.layer {
                let scaleAnim = CABasicAnimation(keyPath: "transform")
                scaleAnim.fromValue = CATransform3DIdentity
                scaleAnim.toValue = Theme.Motion.scaled(layer, by: 0.92)
                scaleAnim.duration = 0.17
                scaleAnim.timingFunction = closeTiming
                scaleAnim.fillMode = .forwards
                scaleAnim.isRemovedOnCompletion = false
                layer.add(scaleAnim, forKey: "kit.pinned.closeScale")
            }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.17
                context.timingFunction = closeTiming
                panel.animator().setFrameOrigin(endOrigin)
                panel.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    panel.close()
                }
            })
        }
    }

    private func closeAction(for itemID: ClipboardItem.ID) -> () -> Void {
        { [weak self] in self?.close(itemID) }
    }

    private func itemID(for panel: PinnedImagePanel) -> ClipboardItem.ID? {
        panels.first(where: { $0.value === panel })?.key
    }

    private func observeTitlesIfNeeded() {
        guard titleObserver == nil else { return }
        titleObserver = core.clipboardStore.observeRevision { [weak self] in
            self?.syncPanelTitles()
        }
    }

    private func syncPanelTitles() {
        let locale = core.settings.language.locale
        let store = core.clipboardStore
        for (id, panel) in panels {
            let title = store.item(id: id)?.displayTitle(locale: locale) ?? ""
            if !title.isEmpty, panel.title != title {
                panel.title = title
            }
        }
    }

    private func makePanel(title: String, frame: CGRect) -> PinnedImagePanel {
        let panel = PinnedImagePanel(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.title = title
        panel.isFloatingPanel = true
        panel.level = .floating
        // Follow regular Spaces, but stay off exclusive fullscreen Spaces.
        panel.collectionBehavior = [.canJoinAllSpaces]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        return panel
    }

    private func install(_ view: some View, in panel: PinnedImagePanel) {
        let hosting = PinnedHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = Theme.Radius.card
        hosting.layer?.cornerCurve = .continuous
        hosting.layer?.masksToBounds = true
        panel.contentView = hosting
        // Apply frame constraints after hosting installation
        if let geometry = panel.geometry {
            panel.minSize = geometry.minimumFrameSize
        }
    }

    private func present(
        _ panel: PinnedImagePanel, itemID: ClipboardItem.ID,
        finalFrame: CGRect, sourceRect: CGRect?
    ) {
        observeExclusiveFullScreenIfNeeded()
        observeTitlesIfNeeded()
        panels[itemID] = panel

        if hidesForExclusiveFullScreen(panel) {
            hideForFullscreen(itemID, panel)
            return
        }
        hiddenForFullscreen.remove(itemID)

        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.setFrame(finalFrame, display: true)
            panel.alphaValue = 1
            panel.markAppliedFrame(finalFrame)
            activate(panel)
            return
        }

        // Pre-layout content at resting size before starting the lift-off transition.
        panel.alphaValue = 0
        panel.setFrame(finalFrame, display: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()

        let dx: CGFloat
        let dy: CGFloat
        if let sourceRect {
            dx = min(max((sourceRect.midX - finalFrame.midX) * 0.52, -240), 240)
            dy = min(max((sourceRect.midY - finalFrame.midY) * 0.52, -200), -52)
        } else {
            dx = 0
            dy = -44
        }

        let targetMinSize = panel.minSize
        let appearTiming = CAMediaTimingFunction(controlPoints: 0.18, 1.04, 0.32, 1.0)
        let fadeTiming = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        panel.isTransitioning = true

        if panel.geometry != nil {
            let startScale: CGFloat = sourceRect != nil ? 0.80 : 0.88
            let startSize = CGSize(
                width: max(1, (finalFrame.width * startScale).rounded()),
                height: max(1, (finalFrame.height * startScale).rounded()))
            let startFrame = CGRect(
                x: (finalFrame.midX + dx - startSize.width / 2).rounded(),
                y: (finalFrame.midY + dy - startSize.height / 2).rounded(),
                width: startSize.width,
                height: startSize.height)
            panel.minSize = NSSize(width: 1, height: 1)
            panel.setFrame(startFrame, display: false)
            activate(panel)

            DispatchQueue.main.async { [weak panel] in
                guard let panel, panel.isVisible, !panel.isClosing else { return }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.14
                    context.timingFunction = fadeTiming
                    panel.animator().alphaValue = 1
                }
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.34
                    context.timingFunction = appearTiming
                    panel.animator().setFrame(finalFrame, display: true)
                }, completionHandler: {
                    MainActor.assumeIsolated {
                        panel.isTransitioning = false
                        panel.minSize = targetMinSize
                        guard !panel.isClosing, !panel.hasUserInteracted else { return }
                        if panel.frame != finalFrame {
                            panel.setFrame(finalFrame, display: true)
                        }
                        panel.markAppliedFrame(panel.frame)
                    }
                })
            }
        } else {
            let startOrigin = CGPoint(
                x: (finalFrame.minX + dx).rounded(),
                y: (finalFrame.minY + dy).rounded())
            panel.setFrameOrigin(startOrigin)
            activate(panel)

            DispatchQueue.main.async { [weak panel] in
                guard let panel, panel.isVisible, !panel.isClosing else { return }
                if let layer = panel.contentView?.layer {
                    let spring = Theme.Motion.spring(
                        "transform",
                        from: Theme.Motion.scaled(layer, by: 0.90),
                        to: CATransform3DIdentity)
                    layer.add(spring, forKey: "kit.pinned.appearScale")
                }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.14
                    context.timingFunction = fadeTiming
                    panel.animator().alphaValue = 1
                }
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.34
                    context.timingFunction = appearTiming
                    panel.animator().setFrameOrigin(finalFrame.origin)
                }, completionHandler: {
                    MainActor.assumeIsolated {
                        panel.isTransitioning = false
                        panel.invalidateShadow()
                        guard !panel.isClosing, !panel.hasUserInteracted else { return }
                        panel.markAppliedFrame(panel.frame)
                    }
                })
            }
        }
    }

    private func pulseAttention(_ panel: PinnedImagePanel) {
        guard panel.isVisible, !panel.isClosing, !panel.isTransitioning,
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { return }
        let restFrame = panel.frame
        panel.isTransitioning = true
        if panel.geometry != nil {
            let popSize = CGSize(
                width: (restFrame.width * 1.035).rounded(),
                height: (restFrame.height * 1.035).rounded())
            let popFrame = CGRect(
                x: (restFrame.midX - popSize.width / 2).rounded(),
                y: (restFrame.midY - popSize.height / 2).rounded(),
                width: popSize.width,
                height: popSize.height)
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.10
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                panel.animator().setFrame(popFrame, display: true)
            }, completionHandler: {
                MainActor.assumeIsolated {
                    guard !panel.isClosing else { return }
                    NSAnimationContext.runAnimationGroup({ context in
                        context.duration = 0.18
                        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                        panel.animator().setFrame(restFrame, display: true)
                    }, completionHandler: {
                        MainActor.assumeIsolated {
                            panel.isTransitioning = false
                            panel.markAppliedFrame(panel.frame)
                        }
                    })
                }
            })
        } else {
            let liftedOrigin = CGPoint(x: restFrame.minX, y: restFrame.minY + 8)
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.09
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                panel.animator().setFrameOrigin(liftedOrigin)
            }, completionHandler: {
                MainActor.assumeIsolated {
                    guard !panel.isClosing else { return }
                    NSAnimationContext.runAnimationGroup({ context in
                        context.duration = 0.18
                        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                        panel.animator().setFrameOrigin(restFrame.origin)
                    }, completionHandler: {
                        MainActor.assumeIsolated {
                            panel.isTransitioning = false
                            panel.markAppliedFrame(panel.frame)
                        }
                    })
                }
            })
        }
    }

    /// Staggers newly opened floating cards slightly when another card already occupies the center.
    private func cascadedCenter(for size: CGSize, in visibleFrame: CGRect) -> CGPoint {
        let inset = min(12, max((min(visibleFrame.width, visibleFrame.height) - 1) / 2, 0))
        let bounds = visibleFrame.insetBy(dx: inset, dy: inset)
        let base = CGPoint(x: bounds.midX, y: bounds.midY)
        let existingCenters = panels.values
            .filter { !$0.isClosing && $0.isVisible }
            .map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }

        let step: CGFloat = 28
        for index in 0..<8 {
            let offset = CGFloat(index) * step
            let candidate = clampCenter(
                CGPoint(x: base.x + offset, y: base.y - offset),
                size: size, in: bounds)
            let overlaps = existingCenters.contains {
                abs($0.x - candidate.x) < 20 && abs($0.y - candidate.y) < 20
            }
            if !overlaps { return candidate }
        }
        return clampCenter(base, size: size, in: bounds)
    }

    private func clampCenter(_ center: CGPoint, size: CGSize, in bounds: CGRect) -> CGPoint {
        let halfW = min(size.width / 2, bounds.width / 2)
        let halfH = min(size.height / 2, bounds.height / 2)
        return CGPoint(
            x: min(max(center.x, bounds.minX + halfW), bounds.maxX - halfW),
            y: min(max(center.y, bounds.minY + halfH), bounds.maxY - halfH))
    }

    private func observeExclusiveFullScreenIfNeeded() {
        guard !observesExclusiveFullScreen else { return }
        observesExclusiveFullScreen = true
        let workspace = NSWorkspace.shared.notificationCenter
        spaceObservers = [
            NotificationToken(
                workspace.addObserver(
                    forName: NSWorkspace.activeSpaceDidChangeNotification,
                    object: nil,
                    queue: .main,
                    using: { [weak self] (_: Notification) -> Void in
                        MainActor.assumeIsolated {
                            self?.handleSpaceChange()
                            return
                        }
                    }
                ),
                center: workspace
            ),
            NotificationToken(
                workspace.addObserver(
                    forName: NSWorkspace.didActivateApplicationNotification,
                    object: nil,
                    queue: .main,
                    using: { [weak self] (_: Notification) -> Void in
                        MainActor.assumeIsolated {
                            self?.handleSpaceChange()
                            return
                        }
                    }
                ),
                center: workspace
            ),
            NotificationToken(
                NotificationCenter.default.addObserver(
                    forName: NSApplication.didChangeScreenParametersNotification,
                    object: nil,
                    queue: .main,
                    using: { [weak self] (_: Notification) -> Void in
                        MainActor.assumeIsolated {
                            self?.panels.values.forEach { $0.fitToScreen() }
                            self?.handleSpaceChange()
                            return
                        }
                    }
                ),
                center: .default
            ),
        ]
    }

    private func handleSpaceChange() {
        scheduleFullscreenSync()
    }

    private func scheduleFullscreenSync() {
        syncFullscreenVisibility()
        fullscreenSyncTask?.cancel()
        fullscreenSyncTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            syncFullscreenVisibility()
        }
    }

    private func syncFullscreenVisibility() {
        for (itemID, panel) in panels {
            if hidesForExclusiveFullScreen(panel) {
                hideForFullscreen(itemID, panel)
            } else if hiddenForFullscreen.remove(itemID) != nil {
                panel.orderFrontRegardless()
            }
        }
    }

    private func hideForFullscreen(_ itemID: ClipboardItem.ID, _ panel: PinnedImagePanel) {
        hiddenForFullscreen.insert(itemID)
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private func hidesForExclusiveFullScreen(_ panel: PinnedImagePanel) -> Bool {
        guard let screen = screen(for: panel) else { return false }
        return ExclusiveFullScreen.contains(screen)
    }

    private func screen(for panel: NSPanel) -> NSScreen? {
        panel.screen
            ?? NSScreen.screens.first {
                NSMouseInRect(
                    NSPoint(x: panel.frame.midX, y: panel.frame.midY), $0.frame, false)
            }
            ?? NSScreen.main
    }

    private func targetVisibleFrame() -> CGRect {
        targetScreen()?.visibleFrame ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1_280, height: 800)
    }

    private func targetScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }
}

/// Exclusive macOS fullscreen (a dedicated Space that owns the whole display), not a zoomed
/// window that still leaves the menu bar visible.
@MainActor
private enum ExclusiveFullScreen {
    static func contains(_ screen: NSScreen) -> Bool {
        let frame = screen.frame
        let visible = screen.visibleFrame
        // A zoomed window keeps the menu bar, so `visibleFrame` is inset from `frame`.
        guard abs(frame.width - visible.width) < 1, abs(frame.height - visible.height) < 1 else {
            return false
        }
        return hasWindowCoveringDisplay(screen)
    }

    /// A layer-0 window that fills `screen.frame` (including the menu-bar strip). Finder's
    /// desktop and the Dock are excluded so an auto-hidden menu bar on the Desktop is not
    /// treated as fullscreen.
    private static func hasWindowCoveringDisplay(_ screen: NSScreen) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return false }

        let screenFrame = screen.frame
        let ourPID = ProcessInfo.processInfo.processIdentifier
        for window in info {
            guard let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0,
                let alpha = (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                alpha > 0.9,
                let ownerPID = (window[kCGWindowOwnerPID as String] as? NSNumber)?.intValue,
                ownerPID != Int(ourPID),
                let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                let x = bounds["X"], let y = bounds["Y"],
                let width = bounds["Width"], let height = bounds["Height"]
            else { continue }

            let owner = window[kCGWindowOwnerName as String] as? String ?? ""
            if owner == "Window Server" || owner == "Dock" { continue }

            let cocoa = cocoaRect(fromCGWindow: CGRect(x: x, y: y, width: width, height: height))
            guard abs(cocoa.width - screenFrame.width) < 4,
                abs(cocoa.height - screenFrame.height) < 4,
                cocoa.intersects(screenFrame)
            else { continue }
            return true
        }
        return false
    }

    /// `kCGWindowBounds` origin is the top-left of the primary display, Y increasing down.
    private static func cocoaRect(fromCGWindow bounds: CGRect) -> CGRect {
        let primaryHeight =
            NSScreen.screens.first { $0.frame.origin == .zero }?.frame.height
            ?? NSScreen.main?.frame.height
            ?? bounds.height
        return CGRect(
            x: bounds.origin.x,
            y: primaryHeight - bounds.origin.y - bounds.height,
            width: bounds.width,
            height: bounds.height
        )
    }
}
