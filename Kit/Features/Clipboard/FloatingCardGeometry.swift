import AppKit

/// Automatic sizing policy for floating image cards. Displays screenshots at their 1:1 Retina
/// logical size whenever they fit comfortably on screen, scaling oversized images down cleanly
/// while preserving exact aspect ratio and avoiding artificial letterbox bars.
struct FloatingCardGeometry {
    /// Minimum frame dimensions so the close button (`28×28` with `10pt` padding) and drag/resize
    /// bands always remain usable without padding out panoramic or tall images.
    static let minimumSize = CGSize(width: 112, height: 48)
    static let maxInitialWidth: CGFloat = 1_040
    static let maxInitialHeight: CGFloat = 720
    static let maxInitialScreenRatio: CGFloat = 0.68

    let baseSize: CGSize
    private(set) var center: CGPoint
    private(set) var logarithmicScale: CGFloat = 0

    init(pixelSize: CGSize, backingScale: CGFloat, visibleFrame: CGRect, center: CGPoint? = nil) {
        let bounds = Self.usableBounds(visibleFrame)
        let scale = backingScale.isFinite && backingScale >= 1 ? backingScale : 2
        let natural = CGSize(
            width: Self.positive(pixelSize.width, fallback: 960) / scale,
            height: Self.positive(pixelSize.height, fallback: 640) / scale
        )
        let maxWidth = min(bounds.width * Self.maxInitialScreenRatio, Self.maxInitialWidth)
        let maxHeight = min(bounds.height * Self.maxInitialScreenRatio, Self.maxInitialHeight)
        let downScale = min(1, maxWidth / natural.width, maxHeight / natural.height)
        let idealScale: CGFloat
        if downScale < 1 {
            idealScale = downScale
        } else if natural.width < Self.minimumSize.width && natural.height < Self.minimumSize.width {
            let boostCap = min(2, maxWidth / natural.width, maxHeight / natural.height)
            let needed = Self.minimumSize.width / max(natural.width, natural.height)
            idealScale = min(max(1, needed), boostCap)
        } else {
            idealScale = 1
        }
        baseSize = CGSize(
            width: min(max((natural.width * idealScale).rounded(), Self.minimumSize.width), bounds.width),
            height: min(max((natural.height * idealScale).rounded(), Self.minimumSize.height), bounds.height)
        )
        let requested = center ?? CGPoint(x: bounds.midX, y: bounds.midY)
        self.center = CGPoint(
            x: min(max(requested.x, bounds.minX + baseSize.width / 2), bounds.maxX - baseSize.width / 2),
            y: min(max(requested.y, bounds.minY + baseSize.height / 2), bounds.maxY - baseSize.height / 2)
        )
    }

    var frame: CGRect {
        let scale = exp(logarithmicScale)
        let size = CGSize(width: baseSize.width * scale, height: baseSize.height * scale)
        return CGRect(
            x: center.x - size.width / 2, y: center.y - size.height / 2,
            width: size.width, height: size.height)
    }

    var minimumFrameSize: CGSize {
        CGSize(width: baseSize.width * minimumScale, height: baseSize.height * minimumScale)
    }

    mutating func adopt(_ frame: CGRect) {
        guard frame.width.isFinite, frame.height.isFinite,
            frame.width > 0, frame.height > 0 else { return }
        logarithmicScale = log(frame.width / baseSize.width)
        center = CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Additive gesture deltas make equal opposite movements reversible. Clamp the stored
    /// scale as well as the frame, so reversing at a boundary responds immediately.
    mutating func zoom(by delta: CGFloat, visibleFrame: CGRect) {
        guard delta.isFinite else { return }
        let bounds = Self.usableBounds(visibleFrame)
        let maximum = max(
            min(
                2 * min(center.x - bounds.minX, bounds.maxX - center.x) / baseSize.width,
                2 * min(center.y - bounds.minY, bounds.maxY - center.y) / baseSize.height
            ), .leastNormalMagnitude)
        let minimum = min(minimumScale, maximum)
        logarithmicScale = min(max(logarithmicScale + delta, log(minimum)), log(maximum))
    }

    /// Reposition only after a deliberate drag or a display change, never during zooming.
    mutating func fit(visibleFrame: CGRect, movedCenter: CGPoint? = nil) {
        let bounds = Self.usableBounds(visibleFrame)
        let maximum = min(bounds.width / baseSize.width, bounds.height / baseSize.height)
        logarithmicScale = min(max(logarithmicScale, log(min(minimumScale, maximum))), log(maximum))
        let size = frame.size
        let requested = movedCenter ?? center
        center = CGPoint(
            x: min(max(requested.x, bounds.minX + size.width / 2), bounds.maxX - size.width / 2),
            y: min(max(requested.y, bounds.minY + size.height / 2), bounds.maxY - size.height / 2)
        )
    }

    private var minimumScale: CGFloat {
        max(Self.minimumSize.width / baseSize.width, Self.minimumSize.height / baseSize.height)
    }

    private static func usableBounds(_ visible: CGRect) -> CGRect {
        // Preserve usable bounds even for a temporarily tiny display during reconfiguration.
        let inset = min(12, max((min(visible.width, visible.height) - 1) / 2, 0))
        return visible.insetBy(dx: inset, dy: inset)
    }

    private static func positive(_ value: CGFloat, fallback: CGFloat) -> CGFloat {
        value.isFinite && value > 0 ? value : fallback
    }
}

/// Edge-band resize policy for borderless floating cards. Coordinates use a lower-left origin,
/// matching screen space. Borderless windows only expose a native resize zone outside their
/// frame, so the card claims an inner band instead.
struct FloatingCardResizeEdge: Equatable {
    let x: CGFloat
    let y: CGFloat
    static let band: CGFloat = 10
    static let corner: CGFloat = 20

    static func hit(at point: CGPoint, in bounds: CGRect) -> Self? {
        guard bounds.contains(point) else { return nil }
        let nearLeft = point.x < bounds.minX + band, nearRight = point.x > bounds.maxX - band
        let nearBottom = point.y < bounds.minY + band, nearTop = point.y > bounds.maxY - band
        let nearX = nearLeft || nearRight, nearY = nearBottom || nearTop
        guard nearX || nearY else { return nil }
        // Corners extend along each edge so diagonal resizing is easy to grab
        let x: CGFloat = point.x < bounds.minX + (nearY ? corner : band) ? -1
            : point.x > bounds.maxX - (nearY ? corner : band) ? 1 : 0
        let y: CGFloat = point.y < bounds.minY + (nearX ? corner : band) ? -1
            : point.y > bounds.maxY - (nearX ? corner : band) ? 1 : 0
        return x == 0 && y == 0 ? nil : Self(x: x, y: y)
    }

    var cursorPosition: NSCursor.FrameResizePosition {
        switch (x, y) {
        case (-1, -1): .bottomLeft
        case (-1, 1): .topLeft
        case (1, -1): .bottomRight
        case (1, 1): .topRight
        case (-1, _): .left
        case (1, _): .right
        case (_, -1): .bottom
        default: .top
        }
    }

    /// Aspect-preserving resize anchored at the opposite edge or corner
    func frame(from start: CGRect, delta: CGSize, minimum: CGSize, visible: CGRect) -> CGRect {
        let anchor = CGPoint(x: x < 0 ? start.maxX : x > 0 ? start.minX : start.midX,
                             y: y < 0 ? start.maxY : y > 0 ? start.minY : start.midY)
        let horizontal = x * delta.width / start.width
        let vertical = y * delta.height / start.height
        let change = x == 0 ? vertical : y == 0 ? horizontal
            : (abs(horizontal) > abs(vertical) ? horizontal : vertical)
        let availableWidth = x < 0 ? anchor.x - visible.minX : x > 0
            ? visible.maxX - anchor.x : 2 * min(anchor.x - visible.minX, visible.maxX - anchor.x)
        let availableHeight = y < 0 ? anchor.y - visible.minY : y > 0
            ? visible.maxY - anchor.y : 2 * min(anchor.y - visible.minY, visible.maxY - anchor.y)
        let maximum = max(0.001, min(availableWidth / start.width, availableHeight / start.height))
        let lower = min(max(minimum.width / start.width, minimum.height / start.height), maximum)
        let scale = min(max(1 + change, lower), maximum)
        let size = CGSize(width: start.width * scale, height: start.height * scale)
        return CGRect(x: anchor.x - (x < 0 ? size.width : x == 0 ? size.width / 2 : 0),
                      y: anchor.y - (y < 0 ? size.height : y == 0 ? size.height / 2 : 0),
                      width: size.width, height: size.height)
    }

    /// Free resize for text cards, each axis clamped independently
    func freeFrame(from start: CGRect, delta: CGSize, minimum: CGSize, visible: CGRect) -> CGRect {
        let maxWidth = x < 0 ? start.maxX - visible.minX : visible.maxX - start.minX
        let maxHeight = y < 0 ? start.maxY - visible.minY : visible.maxY - start.minY
        let width = x == 0 ? start.width : min(max(start.width + x * delta.width, minimum.width),
                                              max(minimum.width, maxWidth))
        let height = y == 0 ? start.height : min(max(start.height + y * delta.height, minimum.height),
                                                max(minimum.height, maxHeight))
        return CGRect(x: x < 0 ? start.maxX - width : start.minX,
                      y: y < 0 ? start.maxY - height : start.minY, width: width, height: height)
    }
}
