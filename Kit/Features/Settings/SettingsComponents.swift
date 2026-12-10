import AppKit
import SwiftUI

/// Native macOS 27 Tahoe grouped settings form: inherits automatic Liquid Glass segmented controls,
/// borderless circular-chevron menu pickers, switches, and grouped card chrome.
struct PreferencesForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form {
            content
        }
        .formStyle(.grouped)
        .background(DisableScrollBounce().allowsHitTesting(false))
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .contentMargins(.top, 4, for: .scrollContent)
    }
}

struct PreferencesRow<Content: View>: View {
    let label: LocalizedStringKey
    var alignment: VerticalAlignment = .center
    @ViewBuilder var content: Content

    var body: some View {
        if alignment == .top {
            HStack(alignment: .top, spacing: 12) {
                Text(label)
                Spacer(minLength: 12)
                content
            }
        } else {
            LabeledContent(label) {
                content
            }
        }
    }
}

/// Rex / macOS 27 Tahoe Liquid Glass capsule segmented control: crisp white pill on a subtle
/// capsule track that elevates into an interactive translucent Liquid Glass lens bubble on press/drag.
struct LiquidGlassSegmentedPicker<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> LocalizedStringKey

    @Namespace private var pillNamespace
    @Environment(\.colorScheme) private var colorScheme
    @State private var isPressing = false
    @State private var segmentFrames: [Option: CGRect] = [:]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                segmentItem(for: option)
            }
        }
        .padding(2)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.065))
        )
        .fixedSize()
        .pointerStyle(.default)
        .overlay(ArrowCursorOverlay().allowsHitTesting(false))
        .coordinateSpace(name: "lgSegmentTrack")
        .onPreferenceChange(SegmentFrameKey<Option>.self) { frames in
            segmentFrames = frames
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("lgSegmentTrack"))
                .onChanged { value in
                    if !isPressing {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                            isPressing = true
                        }
                    }
                    if let hit = option(at: value.location.x), hit != selection {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                            selection = hit
                        }
                    }
                }
                .onEnded { value in
                    if let hit = option(at: value.location.x), hit != selection {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                            selection = hit
                        }
                    }
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                        isPressing = false
                    }
                }
        )
    }

    private func segmentItem(for option: Option) -> some View {
        let isSelected = selection == option
        return Text(label(option))
            .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
            .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.82))
            .padding(.horizontal, 12)
            .frame(height: 22)
            .background {
                if isSelected {
                    selectedPillBackground
                        .matchedGeometryEffect(id: "selectedPill", in: pillNamespace)
                }
            }
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: SegmentFrameKey<Option>.self,
                        value: [option: proxy.frame(in: .named("lgSegmentTrack"))]
                    )
                }
            )
            .contentShape(Capsule())
    }

    @ViewBuilder
    private var selectedPillBackground: some View {
        if isPressing {
            Capsule(style: .continuous)
                .fill(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.35))
                .glassEffect(.regular.interactive(), in: Capsule())
                .scaleEffect(x: 1.06, y: 1.12)
        } else {
            Capsule(style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.20) : Color.white)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.25 : 0.10), radius: 1.5, y: 0.5)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.black.opacity(colorScheme == .dark ? 0.15 : 0.06),
                            lineWidth: 0.5)
                )
        }
    }

    private func option(at x: CGFloat) -> Option? {
        if let exact = options.first(where: { option in
            guard let frame = segmentFrames[option] else { return false }
            return x >= frame.minX && x <= frame.maxX
        }) {
            return exact
        }
        return options.min { lhs, rhs in
            let lx = segmentFrames[lhs]?.midX ?? 0
            let rx = segmentFrames[rhs]?.midX ?? 0
            return abs(lx - x) < abs(rx - x)
        }
    }
}

private struct ArrowCursorOverlay: NSViewRepresentable {
    func makeNSView(context: Context) -> ArrowCursorView { ArrowCursorView() }
    func updateNSView(_ nsView: ArrowCursorView, context: Context) {}
}

private final class ArrowCursorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}

private struct SegmentFrameKey<Option: Hashable>: PreferenceKey {
    static var defaultValue: [Option: CGRect] { [:] }
    static func reduce(value: inout [Option: CGRect], nextValue: () -> [Option: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Visual thumbnail preview card for `AppAppearance` (Follow System / Light / Dark).
struct AppearanceSchemeCard: View {
    let appearance: AppAppearance
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    wallpaperBackground
                    miniWindowPreview
                        .padding(8)
                }
                .frame(width: 80, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.14), lineWidth: 0.5)
                )
                .padding(3)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor : Color.clear,
                            lineWidth: 2.5)
                )

                Text(LocalizedStringKey(appearance.title))
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    private var wallpaperBackground: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.04, green: 0.44, blue: 0.96),
                    Color(red: 0.08, green: 0.62, blue: 0.98),
                    Color(red: 0.02, green: 0.34, blue: 0.86),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color(red: 0.32, green: 0.80, blue: 1.0).opacity(0.65), .clear],
                center: .topTrailing,
                startRadius: 2,
                endRadius: 56
            )
        }
    }

    @ViewBuilder
    private var miniWindowPreview: some View {
        switch appearance {
        case .light:
            miniWindow(isDark: false)
        case .dark:
            miniWindow(isDark: true)
        case .system:
            ZStack {
                miniWindow(isDark: false)
                miniWindow(isDark: true)
                    .mask(DiagonalBottomRightTriangle())
            }
        }
    }

    private func miniWindow(isDark: Bool) -> some View {
        let chromeBg = isDark ? Color(white: 0.16) : Color(white: 0.95)
        let bodyBg = isDark ? Color(white: 0.11) : Color.white
        let paneFill = isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
        let border = isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)

        return VStack(spacing: 0) {
            HStack(spacing: 3) {
                Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 4.5, height: 4.5)
                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 4.5, height: 4.5)
                Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 4.5, height: 4.5)
                Spacer()
            }
            .padding(.horizontal, 5)
            .frame(height: 11)
            .background(chromeBg)

            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(paneFill)
                    .frame(height: 9)
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(paneFill)
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(paneFill)
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(bodyBg)
        }
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(border, lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
    }
}

private struct DiagonalBottomRightTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
