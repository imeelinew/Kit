import AppKit
import SwiftUI

/// Modern macOS System Settings scrollable page container with grouped cards.
struct SettingsPageScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 22) {
                content
            }
            .padding(.horizontal, 28)
            .padding(.top, 8)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DisableScrollBounce().allowsHitTesting(false))
        }
    }
}

/// Grouped rounded card matching macOS 26/27 System Settings.
struct SettingsCardSection<Content: View>: View {
    let title: LocalizedStringKey?
    let footer: LocalizedStringKey?
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var colorScheme

    init(
        _ title: LocalizedStringKey? = nil,
        footer: LocalizedStringKey? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.leading, 4)
            }

            VStack(spacing: 0) {
                content
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055),
                        lineWidth: 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            if let footer {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                    Text(footer)
                        .font(.system(size: 11.5))
                }
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .padding(.top, 1)
            }
        }
    }
}

/// Hairline inset divider between rows inside a `SettingsCardSection`.
struct SettingsCardDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.075))
            .frame(height: 0.5)
            .padding(.horizontal, 14)
    }
}

/// Standard key-value row inside a `SettingsCardSection`.
struct SettingsRow<Content: View>: View {
    let label: LocalizedStringKey
    var alignment: VerticalAlignment = .center
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: alignment, spacing: 14) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
            Spacer(minLength: 12)
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 40)
    }
}

/// Standard toggle row inside a `SettingsCardSection`.
struct SettingsToggleRow: View {
    let label: LocalizedStringKey
    @Binding var isOn: Bool
    var disabled: Bool = false

    var body: some View {
        SettingsRow(label: label) {
            Toggle(label, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}

/// Translucent macOS sidebar backdrop via native `NSVisualEffectView`.
struct SettingsSidebarBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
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
                .frame(width: 78, height: 54)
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
                    .mask(
                        DiagonalBottomRightTriangle()
                    )
            }
        }
    }

    private func miniWindow(isDark: Bool) -> some View {
        let chromeBg = isDark ? Color(white: 0.16) : Color(white: 0.95)
        let bodyBg = isDark ? Color(white: 0.11) : Color.white
        let paneFill = isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
        let border = isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)

        return VStack(spacing: 0) {
            // Mini title bar with traffic lights
            HStack(spacing: 3) {
                Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 4.5, height: 4.5)
                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 4.5, height: 4.5)
                Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 4.5, height: 4.5)
                Spacer()
            }
            .padding(.horizontal, 5)
            .frame(height: 11)
            .background(chromeBg)

            // Mini window body with two content cards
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
