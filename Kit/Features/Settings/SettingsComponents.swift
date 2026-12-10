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
