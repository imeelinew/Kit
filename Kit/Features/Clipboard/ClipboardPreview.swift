import AppKit
import SwiftUI

/// Pure content-only Quick Look view for non-image clipboard entries.
struct ClipboardQuickLookContent: View {
    let item: ClipboardItem
    let query: String
    @Bindable var vm: PaletteViewModel
    let store: ClipboardStore
    let settings: AppSettings

    var body: some View {
        let payload = (vm.preparedPreview?.matches(item) == true ? vm.preparedPreview : nil)
            ?? ClipboardPreviewPayload.cached(for: item)
        Group {
            switch item.kind {
            case .text, .path, .link, .markdown:
                let source = item.text ?? ""
                if let terminalText = payload?.terminalText {
                    TerminalTextPreview(layout: terminalText, query: query).equatable()
                } else if item.kind == .markdown, settings.renderMarkdown {
                    MarkdownPreview(source: source, query: query).equatable()
                } else {
                    ClipboardTextPreview(text: source, query: query).equatable()
                }
            case .image:
                EmptyView()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: item.id) {
            if vm.preparedPreview?.matches(item) == true { return }
            let loaded = await ClipboardPreviewPayload.load(
                for: item, imageURL: store.imageURL(for: item), renderMarkdown: settings.renderMarkdown)
            guard !Task.isCancelled else { return }
            vm.acceptPreview(loaded)
        }
    }
}

/// Selection, footer and metadata changes must not reformat unchanged preview text.
struct ClipboardTextPreview: View, Equatable {
    let text: String
    let query: String

    var body: some View {
        let size = NSFont.preferredFont(forTextStyle: .subheadline).pointSize
        AttributedTextPreview(
            nsAttributed: SearchHighlight.nsAttributed(
                text, query: query, font: ClipboardPreviewFont.regular(ofSize: size)),
            contentID: PreviewContentID(source: text, query: query))
    }
}
