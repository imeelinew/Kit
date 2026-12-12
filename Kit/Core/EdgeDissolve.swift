import AppKit
import QuartzCore

/// Floating text cards fade the bottom of the clip view, leaving the indicator untouched.
@MainActor
final class EdgeDissolve {
    let height: CGFloat
    private let mask = CAGradientLayer()

    init(height: CGFloat) {
        self.height = height
        mask.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
    }

    func apply(to clip: NSClipView, content: CGFloat) {
        let bounds = clip.bounds
        guard bounds.height > 0, content > bounds.height + 1 else {
            if clip.layer?.mask === mask { clip.layer?.mask = nil }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if mask.bounds.height != bounds.height || clip.layer?.mask !== mask {
            let stop = 1 - min(height, bounds.height) / bounds.height
            mask.locations = [0, NSNumber(value: Double(stop)), 1]
            mask.startPoint = CGPoint(x: 0.5, y: clip.isFlipped ? 0 : 1)
            mask.endPoint = CGPoint(x: 0.5, y: clip.isFlipped ? 1 : 0)
        }
        mask.frame = bounds
        if clip.layer?.mask !== mask { clip.layer?.mask = mask }
        CATransaction.commit()
    }
}
