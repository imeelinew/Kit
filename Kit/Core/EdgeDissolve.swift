import AppKit
import QuartzCore

/// Edge masks are applied to the clip view so the indicator remains outside the dissolve
enum EdgeDissolve {
    case none
    case bottom(CGFloat)
    case topAndBottom(CGFloat)

    private static let bottomColors: [CGColor] = [
        NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor,
    ]
    private static let topAndBottomColors: [CGColor] = [
        NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor,
    ]

    @MainActor
    func apply(to clip: NSClipView, mask: CAGradientLayer, content: CGFloat) {
        let bounds = clip.bounds
        guard bounds.height > 0 else {
            if clip.layer?.mask != nil { clip.layer?.mask = nil }
            return
        }
        let colors: [CGColor]
        let locations: [NSNumber]
        switch self {
        case .none:
            if clip.layer?.mask != nil { clip.layer?.mask = nil }
            return
        case .bottom(let height):
            guard content > bounds.height + 1 else {
                if clip.layer?.mask != nil { clip.layer?.mask = nil }
                return
            }
            let stop = Double(1 - min(height, bounds.height) / bounds.height)
            colors = Self.bottomColors
            locations = [0, NSNumber(value: stop), 1]
        case .topAndBottom(let height):
            let frac = Double(min(height, bounds.height / 2) / bounds.height)
            colors = Self.topAndBottomColors
            locations = [0, NSNumber(value: frac), NSNumber(value: 1 - frac), 1]
        }
        let startPoint = CGPoint(x: 0.5, y: clip.isFlipped ? 0 : 1)
        let endPoint = CGPoint(x: 0.5, y: clip.isFlipped ? 1 : 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if mask.frame != bounds { mask.frame = bounds }
        if mask.startPoint != startPoint { mask.startPoint = startPoint }
        if mask.endPoint != endPoint { mask.endPoint = endPoint }
        if mask.colors?.count != colors.count { mask.colors = colors }
        if mask.locations != locations { mask.locations = locations }
        if clip.layer?.mask !== mask { clip.layer?.mask = mask }
        CATransaction.commit()
    }
}
