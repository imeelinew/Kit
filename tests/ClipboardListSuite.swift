import AppKit
@testable import Kit

@main
struct ClipboardListSuite {
    @MainActor
    static func main() async {
        _ = NSApplication.shared
        creatingStackKeepsCurrentTab()
        await ClipboardPreviewTests.run()
    }

    @MainActor
    private static func creatingStackKeepsCurrentTab() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ClipboardStore(directory: directory)
        let core = AppCore(clipboardStore: store)
        let palette = core.palette

        palette.beginInlineStackCreate()
        palette.stackNameDraft = "First Stack"
        palette.commitStackName()
        precondition(palette.stackFilter == nil && !palette.isNamingStack)

        let firstStack = store.stacks.first { $0.name == "First Stack" }!
        palette.selectStackTab(firstStack.id)
        palette.beginInlineStackCreate()
        palette.stackNameDraft = "Second Stack"
        palette.commitStackName()
        precondition(palette.stackFilter == firstStack.id && !palette.isNamingStack)
        precondition(store.stacks.contains { $0.name == "Second Stack" })
        print("PASS: creating a stack preserves both Clipboard and existing Stack selection")
    }
}
