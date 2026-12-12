import AppKit
import Foundation
import ImageIO

struct PasteboardSnapshot: Sendable {
    let text: String?
    let imageData: Data?
    let imageIsPNG: Bool
    let sourceBundleID: String?
    let generation: UInt64
}

enum CapturedClipboardContent: Sendable, Equatable {
    case text(String)
    case image(Data)
}

struct ClipboardCapture: Sendable, Equatable {
    let content: CapturedClipboardContent
    let sourceBundleID: String?
    let generation: UInt64
}

/// Serial normalization boundary for pasteboard snapshots. Conversion order now matches observed
/// change order, while large text accounting and image decoding stay off the main actor.
actor ClipboardCapturePipeline {
    static let maxTextBytes = 8 * 1024 * 1024

    func process(_ snapshot: PasteboardSnapshot) -> ClipboardCapture? {
        if let data = snapshot.imageData,
            let png = snapshot.imageIsPNG ? data : Self.normalizedImageData(data)
        {
            return ClipboardCapture(
                content: .image(png), sourceBundleID: snapshot.sourceBundleID,
                generation: snapshot.generation)
        }

        if let text = snapshot.text,
            text.utf8.count <= Self.maxTextBytes,
            text.unicodeScalars.contains(where: { !CharacterSet.whitespacesAndNewlines.contains($0) })
        {
            return ClipboardCapture(
                content: .text(text), sourceBundleID: snapshot.sourceBundleID,
                generation: snapshot.generation)
        }
        return nil
    }

    private static func normalizedImageData(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}

/// Gatekeeper deciding whether an observed pasteboard change may become a capture.
/// Pure so the privacy rules stay testable without a live pasteboard.
enum ClipboardCapturePolicy {
    /// Marker attached to Kit's own writes so monitoring ignores them.
    static let internalType = NSPasteboard.PasteboardType("com.eli.Kit.internal")
    /// Marker identifying a copied text selection from Kit's own interface.
    static let selectionType = NSPasteboard.PasteboardType("com.eli.Kit.selection")
    /// Universal Clipboard has no local source app. Persist the marker itself as its source ID.
    static let remoteType = NSPasteboard.PasteboardType("com.apple.is-remote-clipboard")

    private static let legacyFileURLsType = NSPasteboard.PasteboardType("NSFilenamesPboardType")

    /// Pasteboard markers password managers, browsers, and the OS put on secret copies.
    static let sensitiveTypes: Set<NSPasteboard.PasteboardType> = [
        .init("org.nspasteboard.ConcealedType"),
        .init("org.nspasteboard.TransientType"),
        .init("com.apple.is-sensitive"),
    ]

    static func shouldCapture(
        types: [NSPasteboard.PasteboardType],
        sourceBundleID: String?,
        disabledApps: [String],
        recordRemote: Bool = true
    ) -> Bool {
        // File copies are ignored immediately, even when they also advertise image data.
        if types.contains(internalType) || types.contains(.fileURL) || types.contains(legacyFileURLsType) {
            return false
        }
        if types.contains(where: sensitiveTypes.contains) { return false }
        if types.contains(remoteType) { return recordRemote }
        if let sourceBundleID, disabledApps.contains(sourceBundleID) { return false }
        return true
    }
}
