import CoreGraphics
import Foundation

struct PalettePlacement: Equatable, Codable {
    /// Normalized horizontal offset in [0, 1] within usable width, or nil when snapped to center.
    var horizontalRatio: Double?
    /// Normalized vertical offset in [0, 1] within usable height, or nil when snapped to top guide.
    var verticalRatio: Double?
}

struct PaletteSnapGeometry {
    enum Guide: Hashable { case left, right, top }

    struct State {
        var horizontal: Guide?
        var vertical = false
    }

    struct Result {
        let frame: CGRect
        let entered: Set<Guide>
    }

    let screenFrame: CGRect
    let visibleFrame: CGRect
    let panelSize: CGSize

    init(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        panelSize: CGSize = CGSize(width: Theme.Size.panelWidth, height: Theme.Size.panelHeight)
    ) {
        self.screenFrame = screenFrame
        self.visibleFrame = visibleFrame
        self.panelSize = panelSize
    }

    private var rawTopGuide: CGFloat {
        let reference = Theme.Size.panelHeight
        let factor: CGFloat = screenFrame.height < reference * 1.8 ? 0.54 : 0.73
        return (screenFrame.minY + reference + factor * (screenFrame.height - reference)).rounded()
    }

    /// Centered default window frame; all snap guides align directly to its edges.
    var defaultFrame: CGRect {
        defaultFrame(preferredSize: panelSize)
    }

    /// Bottom-docked Paste-style shelf frame covering the Dock with tight screen-edge insets.
    /// The window frame includes transparent shadow padding around `NSGlassEffectView` so the
    /// visible glass edge sits cleanly `8pt` from the left, right, and bottom of `screenFrame`.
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

    var left: CGFloat { defaultFrame.minX }
    var right: CGFloat { defaultFrame.maxX }
    var top: CGFloat { defaultFrame.maxY }

    func defaultFrame(preferredSize: CGSize) -> CGRect {
        let width = min(preferredSize.width, max(1, visibleFrame.width - 32))
        let height = min(preferredSize.height, max(1, visibleFrame.height - 32))
        return constrained(CGRect(
            x: (visibleFrame.midX - width / 2).rounded(), y: rawTopGuide - height,
            width: width, height: height))
    }

    func frame(for placement: PalettePlacement?) -> CGRect {
        let base = defaultFrame
        guard let placement else { return base }
        let freeWidth = max(0, visibleFrame.width - base.width)
        let freeHeight = max(0, visibleFrame.height - base.height)
        let x: CGFloat = if let ratio = placement.horizontalRatio {
            (visibleFrame.minX + CGFloat(min(max(ratio, 0), 1)) * freeWidth).rounded()
        } else {
            base.minX
        }
        let y: CGFloat = if let ratio = placement.verticalRatio {
            (visibleFrame.minY + CGFloat(min(max(ratio, 0), 1)) * freeHeight).rounded()
        } else {
            base.minY
        }
        return constrained(CGRect(origin: CGPoint(x: x, y: y), size: base.size))
    }

    func placement(for frame: CGRect, snapState: State) -> PalettePlacement? {
        let clamped = constrained(frame)
        let snappedHorizontal = snapState.horizontal != nil || abs(clamped.minX - left) <= 0.5
        let snappedVertical = snapState.vertical || abs(clamped.maxY - top) <= 0.5
        if snappedHorizontal && snappedVertical {
            return nil
        }
        let freeWidth = max(0, visibleFrame.width - clamped.width)
        let freeHeight = max(0, visibleFrame.height - clamped.height)
        let horizontalRatio: Double? = snappedHorizontal
            ? nil
            : (freeWidth > 0 ? Double((clamped.minX - visibleFrame.minX) / freeWidth) : 0.5)
        let verticalRatio: Double? = snappedVertical
            ? nil
            : (freeHeight > 0 ? Double((clamped.minY - visibleFrame.minY) / freeHeight) : 0.5)
        return PalettePlacement(horizontalRatio: horizontalRatio, verticalRatio: verticalRatio)
    }

    func initialState(for frame: CGRect) -> State {
        State(
            horizontal: abs(frame.minX - left) <= 0.5 ? .left : nil,
            vertical: abs(frame.maxY - top) <= 0.5
        )
    }

    func snap(_ proposed: CGRect, state: inout State) -> Result {
        var frame = constrained(proposed)
        let previous = state
        let targets: [(Guide, CGFloat)] = [(.left, left), (.right, right - frame.width)]
        if let active = state.horizontal,
            let target = targets.first(where: { $0.0 == active }),
            abs(frame.minX - target.1) <= 14
        {
            frame.origin.x = target.1
        } else if let nearest = targets.min(by: {
            abs(frame.minX - $0.1) < abs(frame.minX - $1.1)
        }), abs(frame.minX - nearest.1) <= 8 {
            state.horizontal = nearest.0
            frame.origin.x = nearest.1
        } else {
            state.horizontal = nil
        }

        let verticalDistance = abs(frame.maxY - top)
        state.vertical = verticalDistance <= (state.vertical ? 14 : 8)
        if state.vertical { frame.origin.y = top - frame.height }

        // A guide outside the usable area must never pull the window offscreen
        frame = constrained(frame)
        if let horizontal = state.horizontal,
            let target = targets.first(where: { $0.0 == horizontal }),
            abs(frame.minX - target.1) > 0.5
        {
            state.horizontal = nil
        }
        if abs(frame.maxY - top) > 0.5 { state.vertical = false }

        var entered: Set<Guide> = []
        if let horizontal = state.horizontal, horizontal != previous.horizontal {
            entered.insert(horizontal)
        }
        if state.vertical && !previous.vertical { entered.insert(.top) }
        return Result(frame: frame, entered: entered)
    }

    private func constrained(_ proposed: CGRect) -> CGRect {
        var frame = proposed
        frame.size.width = min(frame.width, visibleFrame.width)
        frame.size.height = min(frame.height, visibleFrame.height)
        frame.origin.x = min(max(frame.minX, visibleFrame.minX), visibleFrame.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visibleFrame.minY), visibleFrame.maxY - frame.height)
        return frame
    }
}
