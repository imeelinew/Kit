import AppKit
import CryptoKit
import ImageIO
import Synchronization

/// Stable identity for the normalized PNG payload owned by the clipboard store.
enum ImageFingerprint {
    static func digest(data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Downsampled, memory-capped image loading for the clipboard UI: ImageIO decodes each on-disk image to exactly the pixel size needed and caches it in a system-evicted `NSCache`.
enum ImageThumbnail {
    static let rowMaxPixel: CGFloat = 512
    static let fileDidChange = Notification.Name("com.eli.Kit.fileAppearanceDidChange")
    private static let cardDiskCache = ClipboardCardThumbnailCache()

    private final class ManagedImageDirectories: Sendable {
        private let paths = Mutex<Set<String>>([])

        func register(_ url: URL) {
            _ = paths.withLock { $0.insert(url.standardizedFileURL.path) }
        }

        func contains(_ url: URL) -> Bool {
            paths.withLock { $0.contains(url.standardizedFileURL.path) }
        }
    }

    private static let managedImageDirectories = ManagedImageDirectories()

    // Originals have unique paths. Only explicit removal invalidates their previews.
    static func fileVersion(for url: URL) -> UInt64 {
        rowCache.epoch(for: url.standardizedFileURL.path)
    }

    static func registerManagedImageDirectory(_ url: URL) {
        managedImageDirectories.register(url)
    }

    enum Priority: Int, Sendable {
        case visibleRow, preview, prefetch
    }

    /// `NSCache` is thread-safe but not annotated `Sendable`, so cross-thread use (a detached decode populating what the main actor reads) needs the guarantee asserted once here.
    final class ImageCache: @unchecked Sendable {
        let values = NSCache<NSString, NSImage>()
        let pixelSizes = NSCache<NSString, NSValue>()
        private struct State: Sendable {
            var generation: UInt64 = 0
            var invalidationGeneration: UInt64 = 0
            var epochs: [String: UInt64] = [:]
            var keysByPath: [String: Set<String>] = [:]
            var trackedKeyCount = 0
        }
        private let state = Mutex(State())
        private let metadataLimit: Int

        init(metadataLimit: Int = 2_048) {
            precondition(metadataLimit > 0)
            self.metadataLimit = metadataLimit
        }

        struct Snapshot: Sendable {
            let generation: UInt64
            let epoch: UInt64
            let invalidationGeneration: UInt64
        }

        func snapshot(for path: String) -> Snapshot {
            state.withLock { state in
                Snapshot(generation: state.generation, epoch: state.epochs[path] ?? 0,
                         invalidationGeneration: state.invalidationGeneration)
            }
        }

        func isCurrent(_ snapshot: Snapshot, for path: String) -> Bool {
            state.withLock { state in
                if snapshot.generation == state.generation {
                    return snapshot.epoch == (state.epochs[path] ?? 0)
                }
                // Capacity eviction forgets epochs, but does not invalidate decoded content
                // If a real invalidation also occurred, conservatively reject the old result
                return snapshot.invalidationGeneration == state.invalidationGeneration
            }
        }

        func epoch(for path: String) -> UInt64 {
            state.withLock { $0.epochs[path] ?? 0 }
        }

        func insert(
            _ image: NSImage, forKey key: NSString, path: String, epoch: UInt64,
            cost: Int, generation: UInt64
        ) {
            let keyString = key as String
            state.withLock { state in
                guard generation == state.generation, epoch == (state.epochs[path] ?? 0) else { return }
                if state.trackedKeyCount + state.epochs.count >= metadataLimit {
                    evictLocked(&state)
                    return
                }
                values.setObject(image, forKey: key, cost: cost)
                if state.keysByPath[path, default: []].insert(keyString).inserted { state.trackedKeyCount += 1 }
            }
        }

        func storeSize(_ size: CGSize, for path: String, snapshot: Snapshot) {
            state.withLock { state in
                guard snapshot.generation == state.generation, snapshot.epoch == (state.epochs[path] ?? 0) else { return }
                pixelSizes.setObject(NSValue(size: size), forKey: path as NSString)
            }
        }

        /// Drops one source. In-flight decodes of that path cannot repopulate the cache.
        func invalidate(path: String) {
            state.withLock { state in
                state.invalidationGeneration &+= 1
                if state.trackedKeyCount + state.epochs.count >= metadataLimit {
                    evictLocked(&state)
                    return
                }
                state.epochs[path] = (state.epochs[path] ?? 0) &+ 1
                pixelSizes.removeObject(forKey: path as NSString)
                let keys = state.keysByPath.removeValue(forKey: path) ?? []
                state.trackedKeyCount -= keys.count
                for key in keys { values.removeObject(forKey: key as NSString) }
            }
        }

        func purge() {
            state.withLock { state in
                state.invalidationGeneration &+= 1
                evictLocked(&state)
            }
        }

        // NSCache eviction does not remove our metadata, so bound it independently
        private func evictLocked(_ state: inout State) {
            state.generation &+= 1
            state.epochs.removeAll()
            state.keysByPath.removeAll()
            state.trackedKeyCount = 0
            values.removeAllObjects()
            pixelSizes.removeAllObjects()
        }
    }

    /// Small row thumbnails (≤ `rowThreshold` px), byte-bounded and kept warm across palette dismissals so re-opening draws instantly.
    private static let rowCache: ImageCache = {
        let cache = ImageCache()
        cache.pixelSizes.countLimit = 512
        cache.values.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    /// Large previews (> `rowThreshold` px), byte-bounded (not object-count, which leaked) and purged on palette close so browsing memory stays flat.
    private static let previewCache: ImageCache = {
        let cache = ImageCache()
        cache.values.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    private static func pick(_ maxPixel: Int) -> ImageCache {
        maxPixel <= Int(rowMaxPixel) ? rowCache : previewCache
    }

    private static func cacheKey(_ url: URL, _ maxPixel: Int) -> NSString {
        "\(url.path)#\(maxPixel)" as NSString
    }

    struct DecodeRequest: Hashable, Sendable {
        let url: URL
        let maxPixel: Int
        let generation: UInt64
        let cacheEpoch: UInt64
    }

    /// A freshly-decoded, thereafter-immutable image is safe to move across the actor boundary.
    struct Decoded: @unchecked Sendable {
        let image: NSImage?
        var cost: Int = 0
        static let empty = Decoded(image: nil)
    }

    actor DecodeCoordinator {
        /// Cancellation can arrive before actor registration or completion; record it synchronously.
        private final class Consumer: Sendable {
            private enum State: Sendable { case waiting, cancelled, completed }
            private let state = Mutex<State>(.waiting)

            func cancel() {
                state.withLock { if $0 == .waiting { $0 = .cancelled } }
            }
            var isCancelled: Bool { state.withLock { $0 == .cancelled } }
            func complete() -> Bool {
                state.withLock { state in
                    guard state == .waiting else { return false }
                    state = .completed
                    return true
                }
            }
        }

        private struct Waiter {
            let consumer: Consumer
            let continuation: CheckedContinuation<Decoded, Never>
            let priority: Priority
        }

        private struct Job {
            let request: DecodeRequest
            var waiters: [UUID: Waiter]
            var worker: Task<Void, Never>?
        }

        private let limit: Int
        private let previewLimit: Int
        private let decodeImage: @Sendable (DecodeRequest) -> Decoded
        private let cacheImage: @Sendable (DecodeRequest, Decoded) -> Void
        private var jobs: [UUID: Job] = [:]
        private var requestJobs: [DecodeRequest: UUID] = [:]
        private var queue: [UUID] = []
        private var running = 0
        private var runningPreviews = 0

        init(limit: Int, previewLimit: Int? = nil, decode: @escaping @Sendable (DecodeRequest) -> Decoded,
             cache: @escaping @Sendable (DecodeRequest, Decoded) -> Void) {
            precondition(limit > 0)
            self.limit = limit
            self.previewLimit = previewLimit ?? limit
            precondition(self.previewLimit > 0 && self.previewLimit <= limit)
            decodeImage = decode
            cacheImage = cache
        }

        func decode(_ request: DecodeRequest, priority: Priority? = nil) async -> Decoded {
            let id = UUID()
            let consumer = Consumer()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    guard !Task.isCancelled, !consumer.isCancelled else {
                        continuation.resume(returning: .empty)
                        return
                    }
                    let waiter = Waiter(consumer: consumer, continuation: continuation,
                        priority: priority ?? (request.maxPixel <= Int(rowMaxPixel) ? .visibleRow : .preview))
                    if let jobID = requestJobs[request] {
                        jobs[jobID]?.waiters[id] = waiter
                    } else {
                        let jobID = UUID()
                        jobs[jobID] = Job(request: request, waiters: [id: waiter])
                        requestJobs[request] = jobID
                        queue.append(jobID)
                    }
                    startQueued()
                }
            } onCancel: {
                consumer.cancel()
                Task { await self.cancel(id, request: request) }
            }
        }

        private func cancel(_ id: UUID, request: DecodeRequest) {
            guard let jobID = requestJobs[request],
                  let waiter = jobs[jobID]?.waiters.removeValue(forKey: id)
            else { return }
            waiter.continuation.resume(returning: .empty)
            guard let job = jobs[jobID], job.waiters.isEmpty else { return }
            if let worker = job.worker {
                // Keep started row work reusable when the user scrolls back. Large previews
                // still cancel as soon as their last consumer leaves.
                if request.maxPixel > Int(rowMaxPixel) {
                    requestJobs[request] = nil
                    worker.cancel()
                }
                // ImageIO is synchronous: keep its slot until the worker actually finishes.
            } else {
                requestJobs[request] = nil
                jobs[jobID] = nil
                queue.removeAll { $0 == jobID }
            }
        }

        private func startQueued() {
            while running < limit, !queue.isEmpty {
                // A preview cannot take the slot reserved for visible row images. Already
                // running synchronous work cannot be preempted, so bound previews at start.
                var selected: (index: Int, priority: Int)?
                for index in queue.indices {
                    guard let job = jobs[queue[index]] else {
                        selected = (index, .min)
                        break
                    }
                    guard job.request.maxPixel <= Int(rowMaxPixel) || runningPreviews < previewLimit else {
                        continue
                    }
                    let priority = job.waiters.values.lazy.map(\.priority.rawValue).min() ?? .max
                    if priority < selected?.priority ?? .max { selected = (index, priority) }
                }
                guard let index = selected?.index else { break }
                let jobID = queue.remove(at: index)
                guard var job = jobs[jobID] else { continue }
                // Skip consumers cancelled before their cancellation message reaches this actor.
                for (id, waiter) in job.waiters where waiter.consumer.isCancelled {
                    job.waiters[id] = nil
                    waiter.continuation.resume(returning: .empty)
                }
                guard !job.waiters.isEmpty else {
                    jobs[jobID] = nil
                    requestJobs[job.request] = nil
                    continue
                }
                let request = job.request
                let decodeImage = decodeImage
                job.worker = Task.detached(priority: .userInitiated) {
                    let result = Task.isCancelled ? .empty : decodeImage(request)
                    await self.finish(jobID, result: result)
                }
                jobs[jobID] = job
                running += 1
                if request.maxPixel > Int(rowMaxPixel) { runningPreviews += 1 }
            }
        }

        private func finish(_ jobID: UUID, result: Decoded) {
            guard let job = jobs.removeValue(forKey: jobID) else { return }
            running -= 1
            if job.request.maxPixel > Int(rowMaxPixel) { runningPreviews -= 1 }
            if requestJobs[job.request] == jobID { requestJobs[job.request] = nil }
            let active = job.waiters.values.filter { $0.consumer.complete() }
            // Started rows warm the bounded cache even after scrolling away. Preview
            // results still require a consumer; cache generations guard both paths.
            if (!active.isEmpty || job.request.maxPixel <= Int(rowMaxPixel)), job.worker?.isCancelled == false {
                cacheImage(job.request, result)
            }
            for waiter in job.waiters.values {
                waiter.continuation.resume(returning: waiter.consumer.isCancelled ? .empty : result)
            }
            startQueued()
        }
    }

    private static let decodeCoordinator = DecodeCoordinator(
        limit: min(4, max(2, ProcessInfo.processInfo.activeProcessorCount / 2)),
        previewLimit: 1,
        decode: { load($0.url, maxPixel: $0.maxPixel) },
        cache: { request, result in
            guard let image = result.image else { return }
            pick(request.maxPixel).insert(
                image, forKey: cacheKey(request.url, request.maxPixel),
                path: request.url.standardizedFileURL.path, epoch: request.cacheEpoch,
                cost: result.cost, generation: request.generation)
        })

    /// Frees the large preview bitmaps on palette dismiss; row thumbnails stay warm for an instant re-open.
    static func purgePreviews() {
        previewCache.purge()
    }

    /// Drops one source from memory and disk thumbnails. Other images stay cached.
    /// A bumped epoch rejects an in-flight decode that would otherwise restore the deleted image.
    static func removeCachedImage(for url: URL) {
        let path = url.standardizedFileURL.path
        rowCache.invalidate(path: path)
        previewCache.invalidate(path: path)
        cardDiskCache.remove(for: url)
    }

    static func removeCachedRows(in imagesDirectory: URL) {
        rowCache.purge()
        previewCache.purge()
        cardDiskCache.removeAll(in: imagesDirectory)
    }

    @MainActor
    final class CardThumbnailPrefetcher {
        private var tasks: [URL: (id: UUID, task: Task<Void, Never>)] = [:]

        isolated deinit { cancel() }

        func cancel() {
            for entry in tasks.values { entry.task.cancel() }
            tasks.removeAll()
        }

        /// The caller supplies a bounded viewport neighborhood, ordered by scroll direction.
        func update(_ urls: [URL]) {
            let desired = Set(urls)
            for url in tasks.keys.filter({ !desired.contains($0) }) {
                tasks.removeValue(forKey: url)?.task.cancel()
            }
            for url in urls where tasks[url] == nil && cached(url, maxPixel: rowMaxPixel) == nil {
                let id = UUID()
                let task = Task { [weak self] in
                    _ = await loadAsync(url, maxPixel: rowMaxPixel, priority: .prefetch)
                    if self?.tasks[url]?.id == id { self?.tasks[url] = nil }
                }
                tasks[url] = (id, task)
            }
        }
    }

    /// Cache-only lookup (never touches disk) so views render an already-decoded thumbnail on the same frame.
    static func cached(_ url: URL, maxPixel: CGFloat) -> NSImage? {
        let maxPixel = Int(maxPixel)
        return pick(maxPixel).values.object(
            forKey: cacheKey(url, maxPixel))
    }

    /// Capacity eviction never discards a valid decode, source invalidation still rejects stale results
    static func loadAsync(_ url: URL, maxPixel: CGFloat, priority: Priority? = nil) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        let maxPixel = Int(maxPixel)
        let path = url.standardizedFileURL.path
        let cache = pick(maxPixel)
        let snapshot = cache.snapshot(for: path)
        if let cached = cache.values.object(
            forKey: cacheKey(url, maxPixel)) { return cached }
        let decoded = await decodeCoordinator.decode(DecodeRequest(
            url: url, maxPixel: maxPixel, generation: snapshot.generation, cacheEpoch: snapshot.epoch),
            priority: priority)
        guard !Task.isCancelled, cache.isCurrent(snapshot, for: path) else { return nil }
        return decoded.image
    }

    /// ImageIO is synchronous; cancellation checks surround the expensive decode and bitmap creation.
    private static func load(_ url: URL, maxPixel: Int) -> Decoded {
        autoreleasepool {
            guard !Task.isCancelled else { return .empty }
            let usesDiskCache = maxPixel == Int(rowMaxPixel)
                && managedImageDirectories.contains(url.deletingLastPathComponent())
            let ticket = usesDiskCache ? cardDiskCache.ticket(for: url) : nil
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
            let cachedImage: CGImage? = ticket.flatMap { ticket in
                guard let cachedURL = cardDiskCache.cachedURL(for: ticket),
                    let source = CGImageSourceCreateWithURL(cachedURL as CFURL, sourceOptions)
                else { return nil }
                return CGImageSourceCreateImageAtIndex(
                    source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            }
            let cgImage: CGImage
            if let cachedImage {
                cgImage = cachedImage
            } else {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions), !Task.isCancelled,
                    let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                    !Task.isCancelled
                else { return .empty }
                cgImage = decoded
                if let ticket {
                    Task.detached(priority: .utility) {
                        cardDiskCache.store(decoded, for: ticket)
                    }
                }
            }
            guard !Task.isCancelled else { return .empty }
            let image = NSImage(
                cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            return Decoded(image: image, cost: cgImage.bytesPerRow * cgImage.height)
        }
    }

    static func cachedPixelSize(of url: URL) -> CGSize? {
        rowCache.pixelSizes.object(forKey: url.standardizedFileURL.path as NSString)?.sizeValue
    }

    /// Read the original dimensions once for cards, the palette and Quick Look.
    static func pixelSize(of url: URL) -> CGSize? {
        if let size = cachedPixelSize(of: url) { return size }
        let path = url.standardizedFileURL.path
        let snapshot = rowCache.snapshot(for: path)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? CGFloat,
            let height = props[kCGImagePropertyPixelHeight] as? CGFloat,
            width > 0, height > 0
        else { return nil }
        let size = CGSize(width: width, height: height)
        rowCache.storeSize(size, for: path, snapshot: snapshot)
        return size
    }
}
