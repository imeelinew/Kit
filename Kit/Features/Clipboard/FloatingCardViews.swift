import AppKit
import Observation
import SwiftUI

/// Window-tracked hover and drag state for floating cards so chrome controls respond
/// immediately even when another application is active.
@Observable
@MainActor
final class FloatingCardChromeState {
    var isHovered = false
    var isHoveringGrabber = false
    var isDragging = false
}

@MainActor
private struct FloatingCardBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    private static let lightTile: Image = makeTile(a: 0.95, b: 0.86)
    private static let darkTile: Image = makeTile(a: 0.22, b: 0.16)

    private static func makeTile(a: CGFloat, b: CGFloat) -> Image {
        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            NSColor(white: a, alpha: 1).setFill()
            NSBezierPath.fill(NSRect(x: 0, y: 0, width: 16, height: 16))
            NSColor(white: b, alpha: 1).setFill()
            NSBezierPath.fill(NSRect(x: 0, y: 0, width: 8, height: 8))
            NSBezierPath.fill(NSRect(x: 8, y: 8, width: 8, height: 8))
            return true
        }
        return Image(nsImage: img)
    }

    var body: some View {
        Rectangle()
            .fill(ImagePaint(image: colorScheme == .dark ? Self.darkTile : Self.lightTile))
            .opacity(colorScheme == .dark ? 0.92 : 0.72)
            .ignoresSafeArea()
    }
}

@MainActor
struct FloatingImageContent: View {
    @Environment(\.colorScheme) private var colorScheme
    let image: NSImage
    let chrome: FloatingCardChromeState
    let onClose: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        ZStack(alignment: .top) {
            FloatingCardBackground()

            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            FloatingCloseButton(action: onClose)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)

            FloatingDragGrabberOverlay(chrome: chrome)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10),
                lineWidth: 0.5)
        )
        .ignoresSafeArea()
    }
}

@MainActor
struct FloatingTextContent: View {
    static let minimumSize = CGSize(width: 200, height: 84)
    private static let headerHeight: CGFloat = 42
    private static let contentInset: CGFloat = 14

    @Environment(\.colorScheme) private var colorScheme
    let text: String
    let kind: ClipboardItem.Kind
    let terminalText: TerminalTextLayout?
    let settings: AppSettings
    let chrome: FloatingCardChromeState
    let onClose: () -> Void

    var body: some View {
        let edge = Self.contentInset
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        ZStack(alignment: .topLeading) {
            preview
                .environment(\.previewTextSelectable, true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(EdgeInsets(top: Self.headerHeight, leading: edge, bottom: edge, trailing: edge))

            FloatingCloseButton(action: onClose)
                .padding(10)

            FloatingDragGrabberOverlay(chrome: chrome)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10),
                lineWidth: 0.5)
        )
        .ignoresSafeArea()
    }

    @ViewBuilder private var preview: some View {
        if let terminalText {
            TerminalTextPreview(layout: terminalText, wrapsLines: true).equatable()
        } else {
            switch kind {
            case .markdown where settings.renderMarkdown:
                MarkdownPreview(source: text).equatable()
            default:
                ClipboardTextPreview(text: text, query: "").equatable()
            }
        }
    }

    static func initialFrame(
        text: String, kind: ClipboardItem.Kind, terminalText: TerminalTextLayout?, visibleFrame: CGRect
    ) -> CGRect {
        let availableWidth = max(1, visibleFrame.width - 24)
        let availableHeight = max(1, visibleFrame.height - 24)
        let pointSize = NSFont.preferredFont(forTextStyle: .subheadline).pointSize
        let font = ClipboardPreviewFont.regular(ofSize: pointSize)
        let edge = contentInset
        let layoutInsets = 2 * edge + PreviewTextView.trailingGutter
        // Extra safety margin accounts for NSLayoutManager vs attributed-string measurement deltas
        // so copied lines preserve their original line breaks without accidental 1-word wrapping.
        let lineFitSafety: CGFloat = 12
        let lines = text.prefix(8_192).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).prefix(64)
        let widths = lines.map { line in
            let sample = line.prefix(240)
            if let terminalText {
                let range = NSRange(sample.startIndex..<sample.endIndex, in: text)
                return terminalText.attributedText.attributedSubstring(from: range).size().width
            }
            return (String(sample) as NSString).size(withAttributes: [.font: font]).width
        }
        let maxLineWidth = widths.max() ?? 0
        let idealWidth = max(ceil(maxLineWidth) + layoutInsets + lineFitSafety, minimumSize.width)
        let widthLimit = terminalText != nil
            ? min((availableWidth * 0.88).rounded(), 1_040)
            : min((availableWidth * 0.72).rounded(), 760)
        let width = min(ceil(idealWidth), max(minimumSize.width, widthLimit))
        let contentWidth = max(1, width - layoutInsets)
        let rows = widths.reduce(CGFloat(0)) { $0 + max(1, ceil($1 / contentWidth)) }
        let rowHeight = terminalText != nil
            ? TerminalTextLayout.lineHeight(for: font) : font.ascender - font.descender + font.leading
        let idealHeight = max(Self.headerHeight + edge + rows * rowHeight + 8, minimumSize.height)
        let maxHeight = min(540, (availableHeight * 0.65).rounded())
        let height = min(ceil(idealHeight), max(minimumSize.height, maxHeight))
        return CGRect(x: visibleFrame.midX - width / 2, y: visibleFrame.midY - height / 2,
                      width: width, height: height)
    }
}

private struct FloatingDragGrabberOverlay: View {
    let chrome: FloatingCardChromeState

    var body: some View {
        GeometryReader { proxy in
            let frame = FloatingCardPanel.grabberVisualRect(forWidth: proxy.size.width)
            let visible = chrome.isHovered || chrome.isDragging
            let active = chrome.isHoveringGrabber || chrome.isDragging

            Capsule(style: .continuous)
                .fill(Color.clear)
                .frame(width: frame.width, height: frame.height)
                .frosted(in: Capsule())
                .overlay {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(active ? 0.56 : 0.36))
                        .frame(width: min(22, max(14, frame.width - 24)), height: 3.5)
                }
                .scaleEffect(visible ? (active ? 1.05 : 1) : 0.88)
                .opacity(visible ? 1 : 0)
                .position(x: frame.midX, y: frame.midY)
                .animation(.spring(response: 0.22, dampingFraction: 0.82), value: visible)
                .animation(.spring(response: 0.18, dampingFraction: 0.78), value: active)
        }
        .allowsHitTesting(false)
    }
}

private struct FloatingCloseButton: View {
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary.opacity(isHovering ? 1 : 0.85))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frosted(in: Circle())
        .scaleEffect(isHovering ? 1.06 : 1)
        .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isHovering)
        .onHover { isHovering = $0 }
        .accessibilityLabel("Close Floating Card")
        .help("Close Floating Card")
    }
}
