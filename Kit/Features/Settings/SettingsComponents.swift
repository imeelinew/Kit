import AppKit
import SwiftUI

/// Native macOS 27 Tahoe grouped settings form: inherits automatic grouped card chrome,
/// switches, circular-chevron menu pickers, and Rex-style section headers & footers.
struct PreferencesForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form {
            content
        }
        .formStyle(.grouped)
        .background(DisableScrollBounce().allowsHitTesting(false))
        .contentMargins(.top, 0, for: .scrollContent)
    }
}

/// Consistent row title + optional Rex-style concise description.
struct SettingsRowTitle: View {
    let title: LocalizedStringKey
    var description: LocalizedStringKey? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2.5) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
            if let description {
                Text(description)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Switch row with optional calm, factual inline description underneath the label.
struct SettingsToggleRow: View {
    let title: LocalizedStringKey
    var description: LocalizedStringKey? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingsRowTitle(title: title, description: description)
        }
        .toggleStyle(.switch)
    }
}

struct PreferencesRow<Content: View>: View {
    let label: LocalizedStringKey
    var description: LocalizedStringKey? = nil
    var alignment: VerticalAlignment = .center
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: alignment, spacing: 14) {
            SettingsRowTitle(title: label, description: description)
            Spacer(minLength: 12)
            content
                .textSelection(.disabled)
        }
    }
}

/// Rex / macOS 27 Tahoe Liquid Glass capsule segmented control: crisp floating pill on a subtle
/// capsule track that inflates into a magnified, interactive Liquid Glass lens on press and drag.
struct LiquidGlassSegmentedPicker<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> Text

    @Namespace private var pillNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isPressing = false
    @State private var dragX: CGFloat?
    @State private var segmentFrames: [Option: CGRect] = [:]

    init(
        options: [Option],
        selection: Binding<Option>,
        @ViewBuilder label: @escaping (Option) -> Text
    ) {
        self.options = options
        self._selection = selection
        self.label = label
    }

    init(
        options: [Option],
        selection: Binding<Option>,
        labelKey: @escaping (Option) -> LocalizedStringKey
    ) {
        self.options = options
        self._selection = selection
        self.label = { Text(labelKey($0)) }
    }

    private var magneticPullX: CGFloat {
        guard isPressing, let dragX, let frame = segmentFrames[selection] else { return 0 }
        let delta = dragX - frame.midX
        return max(-3.5, min(3.5, delta * 0.14))
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                segmentItem(for: option)
            }
        }
        .padding(2)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.065))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04),
                            lineWidth: 0.5)
                )
        )
        .fixedSize()
        .textSelection(.disabled)
        .pointerStyle(.default)
        .overlay(ArrowCursorOverlay().allowsHitTesting(false))
        .coordinateSpace(name: "lgSegmentTrack")
        .onPreferenceChange(SegmentFrameKey<Option>.self) { frames in
            segmentFrames = frames
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("lgSegmentTrack"))
                .onChanged { value in
                    guard isEnabled else { return }
                    dragX = value.location.x
                    if !isPressing {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
                            isPressing = true
                        }
                    }
                    if let hit = option(at: value.location.x), hit != selection {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                            selection = hit
                        }
                    }
                }
                .onEnded { value in
                    guard isEnabled else { return }
                    if let hit = option(at: value.location.x), hit != selection {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                            selection = hit
                        }
                    }
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) {
                        isPressing = false
                        dragX = nil
                    }
                }
        )
        .opacity(isEnabled ? 1 : 0.5)
        .zIndex(isPressing ? 10 : 0)
    }

    private func segmentItem(for option: Option) -> some View {
        let isSelected = selection == option
        let isLensActive = isSelected && isPressing
        return label(option)
            .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
            .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.76))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .scaleEffect(isLensActive ? 1.06 : 1)
            .offset(x: isLensActive ? magneticPullX : 0)
            .padding(.horizontal, 12)
            .frame(height: 24)
            .background {
                if isSelected {
                    selectedPillBackground
                        .offset(x: isLensActive ? magneticPullX : 0)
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
            .zIndex(isSelected ? 2 : 0)
            .contentShape(Capsule())
    }

    @ViewBuilder
    private var selectedPillBackground: some View {
        if isPressing {
            Capsule(style: .continuous)
                .fill(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.22))
                .glassEffect(.regular.interactive(), in: Capsule())
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(colorScheme == .dark ? 0.45 : 0.88),
                                    Color.white.opacity(colorScheme == .dark ? 0.10 : 0.18),
                                    Color.black.opacity(colorScheme == .dark ? 0.18 : 0.06),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                )
                .scaleEffect(x: 1.20, y: 1.42)
                .shadow(
                    color: .black.opacity(colorScheme == .dark ? 0.36 : 0.14),
                    radius: 8, y: 3)
        } else {
            Capsule(style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.20) : Color.white)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.25 : 0.10), radius: 1.5, y: 0.5)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.black.opacity(colorScheme == .dark ? 0.16 : 0.06),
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
                .frame(width: 82, height: 56)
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
