import CoreGraphics
import Foundation

/// Computes the bottom-docked Paste-style Liquid Glass shelf frame for a screen.
struct PaletteSnapGeometry {
    let screenFrame: CGRect

    /// Bottom-docked shelf frame covering the Dock with tight screen-edge insets.
    /// Includes transparent outer shadow padding around `NSGlassEffectView` so the
    /// visible glass edge sits cleanly `panelHorizontalInset` / `panelBottomInset` from `screenFrame`.
    var shelfFrame: CGRect {
        let visibleWidth = max(320, screenFrame.width - Theme.Size.panelHorizontalInset * 2).rounded()
        let visibleHeight = min(Theme.Size.panelHeight, max(240, screenFrame.height - 32)).rounded()
        let visibleX = (screenFrame.midX - visibleWidth / 2).rounded()
        let visibleY = (screenFrame.minY + Theme.Size.panelBottomInset).rounded()

        let padX = Theme.Size.panelShadowPadHorizontal
        let padTop = Theme.Size.panelShadowPadTop
        let padBottom = Theme.Size.panelShadowPadBottom
        return CGRect(
            x: visibleX - padX,
            y: visibleY - padBottom,
            width: visibleWidth + padX * 2,
            height: visibleHeight + padTop + padBottom)
    }
}
