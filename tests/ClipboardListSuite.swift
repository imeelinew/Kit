import AppKit
@testable import Kit

@main
struct ClipboardListSuite {
    @MainActor
    static func main() async {
        _ = NSApplication.shared
        await ClipboardPreviewTests.run()
    }
}
