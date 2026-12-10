import AppKit
import SwiftUI

/// Large Quick Look body: decodes a screen-sized bitmap and letterboxes it into `size`.
struct ImageQuickLookContent: View {
    let url: URL
    let size: CGSize
    var highlights: [CGRect] = []

    var sourceVersion: UInt64 = 0
    @State private var image: NSImage?
    @State private var loadFailed = false
    @State private var textLayout: ImageTextLayout?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if let image {
                ImageTextSelectionOverlay(image: image, layout: textLayout, highlights: highlights)
            } else if loadFailed {
                Image(systemName: "photo.badge.exclamationmark")
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: "\(url.absoluteString)#\(sourceVersion)") {
            textLayout = nil
            let payload = await ImageSearchHighlightPayload.load(url)
            guard !Task.isCancelled else { return }
            textLayout = payload?.layout
        }
        .task(id: "\(url.absoluteString)#\(Int(size.width))x\(Int(size.height))#\(sourceVersion)#\(displayScale)") {
            image = nil
            loadFailed = false
            let maxPixel =
                max(size.width, size.height) * displayScale
            let loaded = await ImageThumbnail.loadAsync(url, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            image = loaded
            loadFailed = loaded == nil
        }
    }
}

private struct ImageTextSelectionOverlay: NSViewRepresentable {
    let image: NSImage
    let layout: ImageTextLayout?
    let highlights: [CGRect]
    @Environment(\.locale) private var locale

    func makeNSView(context: Context) -> ImageTextSelectionView {
        ImageTextSelectionView()
    }

    func updateNSView(_ view: ImageTextSelectionView, context: Context) {
        view.configure(image: image, layout: layout, highlights: highlights)
        view.copyTitle = AppLocalization.string("Copy", locale: locale)
    }
}

private final class ImageTextSelectionView: NSView {
    var copyTitle = "Copy"
    private var textLayout: ImageTextLayout?
    private var imageSize: CGSize = .zero
    private var image: NSImage?
    private var highlights: [CGRect] = []
    private var anchor: Int?
    private var selection: NSRange?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func configure(image: NSImage, layout: ImageTextLayout?, highlights: [CGRect]) {
        if self.image !== image || textLayout?.text != layout?.text { selection = nil; anchor = nil }
        self.image = image
        textLayout = layout
        imageSize = image.size
        self.highlights = highlights
        needsDisplay = true
    }

    private var cachedBoxesBounds: CGSize = .zero
    private var cachedBoxes: [CGRect] = []
    private var cachedLineRects: [CGRect] = []
    private let imageLayer = CALayer()

    private var imageRect: CGRect {
        ImageSearchHighlightOverlay.imageRect(imageSize: imageSize, in: bounds.size)
    }

    private func ensureGeometryCache() {
        guard cachedBoxesBounds != bounds.size || cachedBoxes.count != (textLayout?.regions.count ?? 0) else {
            return
        }
        cachedBoxesBounds = bounds.size
        let rect = imageRect
        let regions = textLayout?.regions ?? []
        var boxes: [CGRect] = []
        boxes.reserveCapacity(regions.count)
        var lines: [Int: CGRect] = [:]
        for region in regions {
            let box = ImageSearchHighlightOverlay.displayRect(region.bounds, imageRect: rect)
            boxes.append(box)
            lines[region.line] = lines[region.line].map { $0.union(box) } ?? box
        }
        cachedBoxes = boxes
        cachedLineRects = lines.values.map { $0.insetBy(dx: -2, dy: -2).intersection(rect) }
    }

    private func updateImageLayer() {
        wantsLayer = true
        if imageLayer.superlayer == nil {
            imageLayer.contentsGravity = .resizeAspect
            imageLayer.zPosition = -1
            layer?.addSublayer(imageLayer)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = imageRect
        imageLayer.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? image
        CATransaction.commit()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        cachedBoxesBounds = .zero
        updateImageLayer()
        needsDisplay = true
    }

    private func regionIndex(at point: CGPoint, nearest: Bool) -> Int? {
        guard let regions = textLayout?.regions, !regions.isEmpty else { return nil }
        ensureGeometryCache()
        if let hit = cachedBoxes.firstIndex(where: { $0.contains(point) }) { return hit }
        guard nearest || cachedLineRects.contains(where: { $0.contains(point) }) else { return nil }
        return cachedBoxes.indices.min { a, b in
            func distance(_ box: CGRect) -> CGFloat {
                let dx = max(box.minX - point.x, 0, point.x - box.maxX)
                let dy = max(box.minY - point.y, 0, point.y - box.maxY)
                return dx * dx + dy * dy
            }
            return distance(cachedBoxes[a]) < distance(cachedBoxes[b])
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        anchor = regionIndex(at: convert(event.locationInWindow, from: nil), nearest: false)
        selection = anchor.flatMap { textLayout?.regions[$0].range }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor, let layout = textLayout,
            let end = regionIndex(at: convert(event.locationInWindow, from: nil), nearest: true)
        else { return }
        let next = NSUnionRange(layout.regions[anchor].range, layout.regions[end].range)
        guard next != selection else { return }
        selection = next
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        updateImageLayer()
        let rect = imageRect
        if !highlights.isEmpty {
            SearchHighlight.highlightColor.setFill()
            let searchPath = NSBezierPath()
            for region in highlights {
                searchPath.append(NSBezierPath(
                    rect: ImageSearchHighlightOverlay.displayRect(region, imageRect: rect)))
            }
            searchPath.fill()
        }
        guard let selection, let regions = textLayout?.regions else { return }
        ensureGeometryCache()
        NSColor.selectedTextBackgroundColor.withAlphaComponent(0.4).setFill()
        let path = NSBezierPath()
        for (idx, region) in regions.enumerated() where NSIntersectionRange(selection, region.range).length > 0 {
            path.append(NSBezierPath(rect: cachedBoxes[idx]))
        }
        path.fill()
    }

    @objc func copy(_ sender: Any?) {
        guard let layout = textLayout, let selection, selection.length > 0 else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString((layout.text as NSString).substring(with: selection), forType: .string)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self,
            event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
            event.charactersIgnoringModifiers?.lowercased() == "c", selection != nil
        else { return super.performKeyEquivalent(with: event) }
        copy(nil)
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard selection != nil else { return nil }
        let menu = NSMenu()
        let item = NSMenuItem(title: copyTitle, action: #selector(copy(_:)), keyEquivalent: "c")
        item.target = self
        menu.addItem(item)
        return menu
    }
}
