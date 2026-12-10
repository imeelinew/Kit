import QuartzCore
import SwiftUI

/// Central design tokens for Kit's shelf and settings UI.
enum Theme {
    enum Motion {
        /// Lively but settled spring shared by content swaps, with a hint of overshoot.
        static let content: Animation = .spring(response: 0.36, dampingFraction: 0.82)

        /// Spring constants mirrored by Core Animation so AppKit and SwiftUI move alike.
        static let springStiffness: CGFloat = 320
        static let springDamping: CGFloat = 26
        static var springTiming: CAMediaTimingFunction {
            CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
        }
        /// Fast curve for scrollbar indicator exit.
        static let exitDuration = 0.11
        static var exitTiming: CAMediaTimingFunction {
            CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        }

        /// Empty states drift up from a soft blur and sink back when replaced.
        static var emptyState: AnyTransition {
            .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.9))
                    .combined(with: .offset(y: 10)).combined(with: .blur(radius: 8)),
                removal: .opacity.combined(with: .scale(scale: 0.94))
                    .combined(with: .offset(y: -6)).combined(with: .blur(radius: 5)))
        }

        static func spring(
            _ keyPath: String, from: Any?, to: Any?, velocity: CGFloat = 0,
            in layer: CALayer? = nil, delay: CFTimeInterval = 0
        ) -> CASpringAnimation {
            let animation = CASpringAnimation(keyPath: keyPath)
            animation.mass = 1
            animation.stiffness = springStiffness
            animation.damping = springDamping
            animation.initialVelocity = velocity
            animation.fromValue = from
            animation.toValue = to
            animation.duration = animation.settlingDuration
            if delay > 0 {
                let now = layer.map { $0.convertTime(CACurrentMediaTime(), from: nil) }
                    ?? CACurrentMediaTime()
                animation.beginTime = now + delay
                animation.fillMode = .backwards
            }
            return animation
        }

        /// Scales around the layer's visual center; AppKit backing layers anchor at their origin.
        static func scaled(_ layer: CALayer, by scale: CGFloat, offsetY: CGFloat = 0) -> CATransform3D {
            let size = layer.bounds.size
            let pivot = CGPoint(x: (0.5 - layer.anchorPoint.x) * size.width,
                                y: (0.5 - layer.anchorPoint.y) * size.height)
            var transform = CATransform3DMakeTranslation(
                pivot.x * (1 - scale), pivot.y * (1 - scale) + offsetY, 0)
            transform = CATransform3DScale(transform, scale, scale, 1)
            return transform
        }
    }

    enum Spacing {
        static let md: CGFloat = 8
        static let lg: CGFloat = 10
        static let xl: CGFloat = 12
    }

    enum Radius {
        static let panel: CGFloat = 26
        static let card: CGFloat = 15
    }

    enum Size {
        static let panelWidth: CGFloat = 1120
        static let panelHeight: CGFloat = 318
        static let panelHorizontalInset: CGFloat = 5
        static let panelBottomInset: CGFloat = 5
        /// Transparent breathing room around `NSGlassEffectView` so its native Liquid Glass rim
        /// and ambient shadow render unclipped without macOS WindowServer's borderless dark edge.
        static let panelShadowPadHorizontal: CGFloat = 5
        static let panelShadowPadTop: CGFloat = 14
        static let panelShadowPadBottom: CGFloat = 5
        static let headerHeight: CGFloat = 44
        /// Vertical breathing room above the top bar.
        static let headerPadding: CGFloat = 8
        static let cardWidth: CGFloat = 236
        static let cardHeight: CGFloat = 236
        static let cardOuterPadding: CGFloat = 4
        static let cardSpacing: CGFloat = 12
        static let cardHeaderHeight: CGFloat = 54
        static let cardHeaderIcon: CGFloat = 82
        static let cardSelectionStroke: CGFloat = 3
        static let menuButton: CGFloat = 32
    }

    enum Colors {
        /// Whitish tint layered into floating Liquid Glass controls so the glass reads frosted.
        static let glassFrost = Color.white.opacity(0.05)
        /// Selection ring accent around the focused clipboard card.
        static let cardSelectionRing = NSColor(srgbRed: 0.18, green: 0.46, blue: 0.98, alpha: 1)
    }
}

extension ClipboardStackColor {
    var nsColor: NSColor {
        switch self {
        case .coral: NSColor(srgbRed: 1.00, green: 0.32, blue: 0.28, alpha: 1)
        case .orange: NSColor(srgbRed: 1.00, green: 0.60, blue: 0.14, alpha: 1)
        case .amber: NSColor(srgbRed: 0.98, green: 0.78, blue: 0.12, alpha: 1)
        case .green: NSColor(srgbRed: 0.22, green: 0.80, blue: 0.44, alpha: 1)
        case .teal: NSColor(srgbRed: 0.16, green: 0.76, blue: 0.84, alpha: 1)
        case .blue: NSColor(srgbRed: 0.18, green: 0.56, blue: 1.00, alpha: 1)
        case .indigo: NSColor(srgbRed: 0.42, green: 0.40, blue: 0.98, alpha: 1)
        case .purple: NSColor(srgbRed: 0.74, green: 0.36, blue: 0.98, alpha: 1)
        case .pink: NSColor(srgbRed: 1.00, green: 0.32, blue: 0.58, alpha: 1)
        }
    }

    var swiftUIColor: Color {
        Color(nsColor: nsColor)
    }
}

extension View {
    /// A floating Liquid Glass control surface (pinned window buttons), interactive for native lensing.
    func frosted(in shape: some Shape) -> some View {
        glassEffect(.regular.interactive().tint(Theme.Colors.glassFrost), in: shape)
            .tint(.clear)
    }
}

private struct BlurTransitionModifier: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.blur(radius: radius)
    }
}

extension AnyTransition {
    /// Softens content into focus as it arrives and out of focus as it leaves.
    static func blur(radius: CGFloat) -> AnyTransition {
        .modifier(
            active: BlurTransitionModifier(radius: radius),
            identity: BlurTransitionModifier(radius: 0))
    }
}
