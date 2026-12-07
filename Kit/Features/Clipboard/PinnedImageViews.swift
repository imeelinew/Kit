import AppKit
import SwiftUI

@MainActor
private struct PinnedCardBackground: View {
    private static let tileImage: Image = {
        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            NSColor(white: 0.94, alpha: 1).setFill()
            NSBezierPath.fill(NSRect(x: 0, y: 0, width: 16, height: 16))
            NSColor(white: 0.82, alpha: 1).setFill()
            NSBezierPath.fill(NSRect(x: 0, y: 0, width: 8, height: 8))
            NSBezierPath.fill(NSRect(x: 8, y: 8, width: 8, height: 8))
            return true
        }
        return Image(nsImage: img)
    }()

    var body: some View {
        Rectangle()
            .fill(ImagePaint(image: Self.tileImage))
            .opacity(0.65)
            .ignoresSafeArea()
    }
}

@MainActor
struct PinnedImageContent: View {
    let image: NSImage
    let onClose: () -> Void


    var body: some View {
        ZStack(alignment: .top) {
            PinnedCardBackground()

            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            PinnedCloseButton(isImage: true, action: onClose)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .ignoresSafeArea()

    }
}

@MainActor
struct PinnedTextContent: View {
    static let minimumSize = CGSize(width: 200, height: 84)
    private static let headerHeight: CGFloat = 42
    private static let contentInset: CGFloat = 14

    let text: String
    let kind: ClipboardItem.Kind
    let terminalText: TerminalTextLayout?
    let settings: AppSettings
    let onClose: () -> Void

    var body: some View {
        let edge = Self.contentInset
        ZStack(alignment: .topLeading) {
            preview
                .environment(\.previewTextSelectable, false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(EdgeInsets(top: Self.headerHeight, leading: edge, bottom: edge, trailing: edge))

            PinnedCloseButton(isImage: false, action: onClose)
                .padding(10)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
    }

    @ViewBuilder private var preview: some View {
        if let terminalText {
            TerminalTextPreview(layout: terminalText).equatable()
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
        let insets = 2 * edge + PreviewTextView.trailingGutter
        let lines = text.prefix(4_096).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).prefix(32)
        let widths = lines.map { line in
            let sample = line.prefix(240)
            if let terminalText {
                let range = NSRange(sample.startIndex..<sample.endIndex, in: text)
                return terminalText.attributedText.attributedSubstring(from: range).size().width
            }
            return (String(sample) as NSString).size(withAttributes: [.font: font]).width
        }
        let idealWidth = max((widths.max() ?? 0) + insets, minimumSize.width)
        let widthLimit = terminalText != nil ? availableWidth : min(540, availableWidth)
        let width = min(ceil(idealWidth), widthLimit)
        let contentWidth = max(1, width - insets)
        let rows = terminalText != nil
            ? CGFloat(lines.count) : widths.reduce(0) { $0 + max(1, ceil($1 / contentWidth)) }
        let rowHeight = terminalText != nil
            ? TerminalTextLayout.lineHeight(for: font) : font.ascender - font.descender + font.leading
        let idealHeight = max(Self.headerHeight + edge + rows * rowHeight + 4, minimumSize.height)
        let height = min(ceil(idealHeight), 360, availableHeight)
        return CGRect(x: visibleFrame.midX - width / 2, y: visibleFrame.midY - height / 2,
                      width: width, height: height)
    }
}

private struct PinnedCloseButton: View {
    private static let systemLabel = NSWindow.standardWindowButton(.closeButton, for: [.titled, .closable])?
        .accessibilityLabel() ?? ""

    let isImage: Bool
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frosted(in: Circle())

        if isImage {
            button.accessibilityLabel("Close Pinned Image").help("Close Pinned Image")
        } else {
            button.accessibilityLabel(Text(verbatim: Self.systemLabel))
        }
    }
}
