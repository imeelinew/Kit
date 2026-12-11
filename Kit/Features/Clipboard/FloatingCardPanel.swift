import AppKit
import Carbon.HIToolbox
import SwiftUI

final class FloatingCardPanel: NSPanel {
    enum PointerTarget: Equatable {
        case closeButton, move, resize(FloatingCardResizeEdge)
    }

    private enum ManagedCursor: Equatable {
        case resize(FloatingCardResizeEdge)
        case grab
    }

    var onClose: (() -> Void)?
    var geometry: FloatingCardGeometry?
    let chrome = FloatingCardChromeState()
    var isTransitioning = false
    var isClosing = false
    private(set) var hasUserInteracted = false
    private var appliedFrame: CGRect?
    private var managedCursor: ManagedCursor?
    private(set) var isRoutingLeftMouseDown = false
    private static let commandModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// Visual frame of the top-center drag pill in top-left SwiftUI coordinates.
    /// Vertically centered with the 28×28 close button (y = 10...38, midY = 24), and shifts right
    /// only on very narrow cards so it never collides with the close button.
    static func grabberVisualRect(forWidth width: CGFloat) -> CGRect {
        let pillWidth = min(52, max(32, width - 96))
        let pillHeight: CGFloat = 20
        let minX: CGFloat = 46
        let centeredX = (width - pillWidth) / 2
        let x = max(minX, min(centeredX, max(minX, width - pillWidth - 10)))
        return CGRect(x: x.rounded(), y: 14, width: pillWidth.rounded(), height: pillHeight)
    }

    /// Lower-left AppKit hit area for the top-center drag pill. Leaves the top 8pt strip free
    /// for top-edge resizing and keeps clear of the close button.
    private static func grabberHitRect(in bounds: CGRect) -> CGRect {
        let visual = grabberVisualRect(forWidth: bounds.width)
        let hitWidth = visual.width + 16
        let hitX = max(42, min(visual.midX - hitWidth / 2, max(42, bounds.width - hitWidth - 6)))
        let topLimit = bounds.maxY - 8
        let bottomLimit = max(bounds.minY, bounds.maxY - 38)
        return CGRect(
            x: hitX,
            y: bottomLimit,
            width: max(0, min(hitWidth, bounds.maxX - hitX - 6)),
            height: max(0, topLimit - bottomLimit))
    }

    func markAppliedFrame(_ rect: CGRect) {
        appliedFrame = rect
    }

    func zoom(by delta: CGFloat) {
        guard !isClosing else { return }
        hasUserInteracted = true
        fitToScreen()
        geometry?.zoom(by: delta, visibleFrame: visibleFrame)
        applyGeometry()
    }

    func fitToScreen() {
        guard !isTransitioning, !isClosing else { return }
        guard var geometry else {
            let bounds = resizeBounds
            let size = CGSize(width: min(frame.width, bounds.width), height: min(frame.height, bounds.height))
            minSize = CGSize(width: min(FloatingTextContent.minimumSize.width, bounds.width),
                             height: min(FloatingTextContent.minimumSize.height, bounds.height))
            let fitted = CGRect(x: min(max(frame.minX, bounds.minX), bounds.maxX - size.width),
                                y: min(max(frame.minY, bounds.minY), bounds.maxY - size.height),
                                width: size.width, height: size.height)
            if fitted != frame { setFrame(fitted, display: true) }
            return
        }
        // Adopt edge resizing before applying the shared gesture sizing policy
        if frame.size != geometry.frame.size {
            geometry.adopt(frame)
        }
        // Adopt any move since the last geometry update before applying the shared sizing policy.
        let movedCenter = frame != appliedFrame ? CGPoint(x: frame.midX, y: frame.midY) : nil
        geometry.fit(visibleFrame: visibleFrame, movedCenter: movedCenter)
        self.geometry = geometry
        applyGeometry()
    }

    private var visibleFrame: CGRect {
        screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1_280, height: 800)
    }

    private var resizeBounds: CGRect {
        let visible = visibleFrame
        let inset = min(12, max(0, (min(visible.width, visible.height) - 1) / 2))
        return visible.insetBy(dx: inset, dy: inset)
    }

    private func applyGeometry() {
        guard let geometry else { return }
        if frame != geometry.frame {
            setFrame(geometry.frame, display: true)
            contentView?.layoutSubtreeIfNeeded()
        }
        appliedFrame = frame
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleShortcut(event) || super.performKeyEquivalent(with: event)
    }

    override var contentView: NSView? {
        didSet { installPointerTracking() }
    }

    override func sendEvent(_ event: NSEvent) {
        if handleShortcut(event) { return }
        if geometry != nil, event.type == .magnify {
            zoom(by: event.magnification)
            return
        }
        // Focus-free hover scroll-to-zoom for floating image cards: works without stealing focus
        // from the active app. Text cards keep normal vertical scrolling.
        if geometry != nil, event.type == .scrollWheel, !isClosing {
            if event.momentumPhase.isEmpty,
                abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX),
                event.scrollingDeltaY != 0
            {
                let directionalY = event.isDirectionInvertedFromDevice
                    ? -event.scrollingDeltaY : event.scrollingDeltaY
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 0.0045 : 0.035
                zoom(by: directionalY * scale)
            }
            return
        }
        // Make text floating cards key only when the user clicks the text content to select/copy,
        // keeping grabber moves, edge resizes, and close clicks completely non-activating.
        let routingLeftMouseDown = event.type == .leftMouseDown
        if routingLeftMouseDown {
            isRoutingLeftMouseDown = true
            if geometry == nil, pointerTarget(at: event.locationInWindow) == nil {
                makeKey()
            }
        }
        defer { if routingLeftMouseDown { isRoutingLeftMouseDown = false } }
        super.sendEvent(event)
        // Apply after hosting dispatch so SwiftUI cannot replace the edge or grabber cursor.
        switch event.type {
        case .mouseMoved, .mouseEntered, .cursorUpdate, .leftMouseUp:
            updateHoverState(at: event.locationInWindow)
            updateCursor(at: event.locationInWindow)
        case .mouseExited:
            updateHoverState(at: nil)
            updateCursor(at: nil)
        default:
            break
        }
    }

    func pointerTarget(at location: CGPoint) -> PointerTarget? {
        guard let contentView else { return nil }
        let point = contentView.convert(location, from: nil)
        let bounds = contentView.bounds
        // Resize geometry uses a lower-left origin in either hosting coordinate system
        let local = CGPoint(x: point.x - bounds.minX,
                            y: contentView.isFlipped ? bounds.maxY - point.y : point.y - bounds.minY)
        let rect = CGRect(origin: .zero, size: bounds.size)
        guard rect.contains(local) else { return nil }
        let close = CGRect(x: 10, y: rect.maxY - 38, width: 28, height: 28)
        if close.contains(local) { return .closeButton }
        if Self.grabberHitRect(in: rect).contains(local) { return .move }
        if let edge = FloatingCardResizeEdge.hit(at: local, in: rect) { return .resize(edge) }
        return nil
    }

    /// Track window movement inside AppKit instead of `performDrag(with:)` so mouse-down
    /// stays non-activating and keeps grabber hover state crisp.
    func trackMove() {
        guard !isClosing else { return }
        hasUserInteracted = true
        chrome.isDragging = true
        NSCursor.closedHand.push()
        let startOrigin = frame.origin
        let startPointer = NSEvent.mouseLocation
        defer {
            NSCursor.pop()
            chrome.isDragging = false
            let pointer = mouseLocationOutsideOfEventStream
            updateHoverState(at: pointer)
            updateCursor(at: pointer)
        }
        while let event = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]),
            event.type == .leftMouseDragged
        {
            let current = NSEvent.mouseLocation
            let proposed = NSPoint(
                x: startOrigin.x + (current.x - startPointer.x),
                y: startOrigin.y + (current.y - startPointer.y)
            )
            if proposed != frame.origin {
                setFrameOrigin(proposed)
            }
        }
    }

    /// Synchronous tracking owns every drag event until mouse up without stealing focus from
    /// whichever application the user is currently working in.
    func trackResize(_ edge: FloatingCardResizeEdge) {
        guard !isClosing else { return }
        hasUserInteracted = true
        let start = frame
        let pointer = NSEvent.mouseLocation
        // Include the start frame so a card partly outside the display never collapses
        let limit = resizeBounds.union(start)
        let minimum = geometry?.minimumFrameSize ?? minSize
        let cursor = NSCursor.frameResize(position: edge.cursorPosition, directions: .all)
        cursor.push()
        defer {
            NSCursor.pop()
            fitToScreen()
            let currentLocation = mouseLocationOutsideOfEventStream
            updateHoverState(at: currentLocation)
            updateCursor(at: currentLocation)
        }
        while let event = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]),
            event.type == .leftMouseDragged
        {
            let current = NSEvent.mouseLocation
            let delta = CGSize(width: current.x - pointer.x, height: current.y - pointer.y)
            let proposed = geometry != nil
                ? edge.frame(from: start, delta: delta, minimum: minimum, visible: limit)
                : edge.freeFrame(from: start, delta: delta, minimum: minimum, visible: limit)
            if proposed != frame {
                setFrame(proposed, display: true)
                cursor.set()
            }
        }
    }

    private func installPointerTracking() {
        guard let contentView else { return }
        // Window-owned tracking delivers hover events even while another app is active
        contentView.addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    private func updateHoverState(at location: CGPoint?) {
        guard let location, let contentView else {
            if chrome.isHovered { chrome.isHovered = false }
            if chrome.isHoveringGrabber { chrome.isHoveringGrabber = false }
            return
        }
        let point = contentView.convert(location, from: nil)
        let inside = contentView.bounds.contains(point)
        if chrome.isHovered != inside { chrome.isHovered = inside }
        let overGrabber = inside && pointerTarget(at: location) == .move
        if chrome.isHoveringGrabber != overGrabber { chrome.isHoveringGrabber = overGrabber }
    }

    private func updateCursor(at location: CGPoint?) {
        let next: ManagedCursor?
        if let location, let target = pointerTarget(at: location) {
            switch target {
            case .resize(let edge): next = .resize(edge)
            case .move: next = .grab
            case .closeButton: next = nil
            }
        } else {
            next = nil
        }

        switch next {
        case .resize(let edge):
            NSCursor.frameResize(position: edge.cursorPosition, directions: .all).set()
        case .grab:
            NSCursor.openHand.set()
        case nil:
            if managedCursor != nil {
                NSCursor.arrow.set()
            }
        }
        managedCursor = next
    }

    private func handleShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
            event.modifierFlags.intersection(Self.commandModifiers) == .command
        else { return false }
        switch Int(event.keyCode) {
        case kVK_ANSI_W:
            if !event.isARepeat { onClose?() }
            return true
        case kVK_ANSI_C:
            guard let textView = firstResponder as? NSTextView,
                textView.selectedRange().length > 0
            else { return false }
            textView.copy(nil)
            return true
        case kVK_ANSI_A:
            guard let textView = firstResponder as? NSTextView else { return false }
            textView.selectAll(nil)
            return true
        default:
            return false
        }
    }
}

/// Intercepts grabber-move and edge-resize clicks while passing close-button clicks, text
/// selection, scrolling, and hover directly through to hosted subviews.
final class FloatingCardHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let panel = window as? FloatingCardPanel, panel.isRoutingLeftMouseDown {
            let windowPoint = superview?.convert(point, to: nil) ?? point
            switch panel.pointerTarget(at: windowPoint) {
            case .move, .resize:
                return self
            case .closeButton, nil:
                break
            }
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        guard let panel = window as? FloatingCardPanel,
            let target = panel.pointerTarget(at: event.locationInWindow)
        else {
            super.mouseDown(with: event)
            return
        }
        switch target {
        case .closeButton:
            super.mouseDown(with: event)
        case .move:
            panel.trackMove()
        case .resize(let edge):
            panel.trackResize(edge)
        }
    }
}
