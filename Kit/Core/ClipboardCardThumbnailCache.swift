import Foundation
import ImageIO
import Synchronization

/// Disposable, lossless card thumbnail images beside the store's immutable originals. All I/O runs
/// on decode workers; the mutex also makes deletion invalidate an in-progress write.
final class ClipboardCardThumbnailCache: Sendable {
    struct Ticket: Sendable {
        let source: URL
        let destination: URL
        let signature: String
        let generation: UInt64
    }

    private struct Entry: Sendable {
        let bytes: Int
        var accessed: Date
    }

    private struct Inventory: Sendable {
        var entries: [URL: Entry] = [:]
        var bytes = 0

        mutating func record(_ url: URL, bytes size: Int, accessed: Date) {
            let old = entries.updateValue(Entry(bytes: size, accessed: accessed), forKey: url)
            bytes += size - (old?.bytes ?? 0)
        }

        mutating func remove(_ url: URL) {
            if ClipboardStore.removeImageFile(at: url), let old = entries.removeValue(forKey: url) {
                bytes -= old.bytes
            }
        }

        mutating func removeVersions(of source: URL) {
            let prefix = ClipboardCardThumbnailCache.prefix(for: source)
            for url in entries.keys.filter({ $0.lastPathComponent.hasPrefix(prefix) }) {
                remove(url)
            }
        }
    }

    private struct State: Sendable {
        var generation: UInt64 = 0
        var directories: [URL: Inventory] = [:]
    }

    private let state = Mutex(State())
    private let byteLimit: Int
    private static let entryKeys: Set<URLResourceKey> = [
        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
    ]
    private static let directoryKeys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]

    init(byteLimit: Int = 64 * 1024 * 1024) {
        precondition(byteLimit > 0)
        self.byteLimit = byteLimit
    }

    static func directory(for source: URL) -> URL {
        source.deletingLastPathComponent().appendingPathComponent(".row-thumbnails-v1", isDirectory: true)
    }

    private static func prefix(for source: URL) -> String {
        ImageFingerprint.digest(data: Data(source.standardizedFileURL.path.utf8)) + "-"
    }

    private static func signature(for source: URL) -> String? {
        // URL resource values can be cached on an existing URL, even after file deletion.
        let freshURL = URL(fileURLWithPath: source.path)
        guard let values = try? freshURL.resourceValues(forKeys: Self.entryKeys),
            values.isRegularFile == true, values.isSymbolicLink != true,
            let size = values.fileSize, let date = values.contentModificationDate
        else { return nil }
        return "\(size)#\(date.timeIntervalSince1970)"
    }

    func ticket(for source: URL) -> Ticket? {
        guard let signature = Self.signature(for: source) else { return nil }
        let suffix = ImageFingerprint.digest(data: Data(signature.utf8))
        let destination = Self.directory(for: source)
            .appendingPathComponent(Self.prefix(for: source) + suffix + ".png")
        return state.withLock { state in
            Ticket(source: source, destination: destination, signature: signature, generation: state.generation)
        }
    }

    func cachedURL(for ticket: Ticket) -> URL? {
        state.withLock { state in
            let freshURL = URL(fileURLWithPath: ticket.destination.path)
            guard ticket.generation == state.generation,
                Self.isCacheDirectory(ticket.destination.deletingLastPathComponent()),
                let values = try? freshURL.resourceValues(forKeys: Self.entryKeys),
                values.isRegularFile == true, values.isSymbolicLink != true
            else { return nil }
            // Persist recency so eviction remains useful after restarting the app, throttled to avoid per-hit writes.
            let now = Date()
            let directory = Self.directory(for: ticket.source)
            let lastAccessed = state.directories[directory]?.entries[ticket.destination]?.accessed
                ?? values.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(lastAccessed) >= 60 {
                try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: ticket.destination.path)
                state.directories[directory]?.entries[ticket.destination]?.accessed = now
            }
            return ticket.destination
        }
    }

    func store(_ image: CGImage, for ticket: Ticket) {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), data.length <= byteLimit else { return }
        state.withLock { state in
            guard ticket.generation == state.generation, Self.signature(for: ticket.source) == ticket.signature
            else { return }
            let directory = Self.directory(for: ticket.source)
            if !Self.isCacheDirectory(directory) {
                state.directories[directory] = nil
                guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil,
                    Self.isCacheDirectory(directory) else { return }
            }
            // Take ownership while locked so mutating the index doesn't copy its dictionary.
            var index = state.directories.removeValue(forKey: directory) ?? inventory(in: directory)
            defer { state.directories[directory] = index }
            index.removeVersions(of: ticket.source)
            let available = byteLimit - data.length
            if index.bytes > available {
                for (url, _) in index.entries.sorted(by: { $0.value.accessed < $1.value.accessed }) {
                    index.remove(url)
                    if index.bytes <= available { break }
                }
            }
            guard index.bytes <= available,
                (try? (data as Data).write(to: ticket.destination, options: .atomic)) != nil
            else { return }
            index.record(ticket.destination, bytes: data.length, accessed: Date())
        }
    }

    func remove(for source: URL) {
        state.withLock { state in
            state.generation &+= 1
            let directory = Self.directory(for: source)
            guard Self.isCacheDirectory(directory) else {
                state.directories[directory] = nil
                return
            }
            var index = state.directories.removeValue(forKey: directory) ?? inventory(in: directory)
            index.removeVersions(of: source)
            if !index.entries.isEmpty { state.directories[directory] = index }
        }
    }

    func removeAll(in imagesDirectory: URL) {
        state.withLock { state in
            state.generation &+= 1
            let directory = Self.directory(for: imagesDirectory.appendingPathComponent("unused.png"))
            try? FileManager.default.removeItem(at: directory)
            state.directories[directory] = nil
        }
    }

    private func inventory(in directory: URL) -> Inventory {
        var index = Inventory()
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(Self.entryKeys),
            options: [.skipsHiddenFiles])) ?? []
        for url in urls {
            guard url.pathExtension == "png",
                let values = try? url.resourceValues(forKeys: Self.entryKeys),
                values.isRegularFile == true, values.isSymbolicLink != true, let bytes = values.fileSize
            else { continue }
            index.record(url, bytes: bytes, accessed: values.contentModificationDate ?? .distantPast)
        }
        return index
    }

    private static func isCacheDirectory(_ directory: URL) -> Bool {
        let freshURL = URL(fileURLWithPath: directory.path)
        guard let values = try? freshURL.resourceValues(forKeys: Self.directoryKeys)
        else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }
}
