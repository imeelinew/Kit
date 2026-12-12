import AppKit
import UniformTypeIdentifiers

@MainActor
final class ClipboardManager {
    /// Marker attached to Kit's own writes so monitoring ignores them.
    static let internalType = ClipboardCapturePolicy.internalType

    private static let pollInterval: TimeInterval = 0.1

    var onItemCaptured: (() -> Void)?

    private let store: ClipboardStore
    private let settings: AppSettings
    private let pipeline = ClipboardCapturePipeline()
    private var timer: Timer?
    private var lastObservedChangeCount = 0
    private var captureTail: Task<Void, Never>?
    /// Pasteboard reads run one at a time. Processing stays ordered behind `captureTail`.
    private var readTail: Task<Void, Never>?
    private(set) var isPaused = false

    init(store: ClipboardStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
    }

    isolated deinit {
        timer?.invalidate()
        captureTail?.cancel()
        readTail?.cancel()
    }

    func start() {
        guard timer == nil, !isPaused else { return }
        // Ignore anything copied before launch or while paused.
        lastObservedChangeCount = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = Self.pollInterval * 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if paused {
            timer?.invalidate()
            timer = nil
            captureTail?.cancel()
            captureTail = nil
            // Keep the read barrier until synchronous pasteboard access has returned.
        } else {
            start()
        }
    }

    /// Observe quickly, snapshot off-main, then process captures in observed order. Reading the
    /// source and exclusion list at change detection narrows the old 0.5-second attribution race.
    private func poll() {
        let pasteboard = NSPasteboard.general
        let changeCount = pasteboard.changeCount
        guard changeCount != lastObservedChangeCount else { return }
        lastObservedChangeCount = changeCount

        let types = pasteboard.types ?? []
        let disabledApps = settings.clipboardDisabledApps
        let recordRemote = settings.recordRemoteClipboard
        let sourceBundleID: String? = if types.contains(ClipboardCapturePolicy.remoteType) {
            ClipboardCapturePolicy.remoteType.rawValue
        } else if types.contains(ClipboardCapturePolicy.selectionType) {
            Bundle.main.bundleIdentifier
        } else {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        }
        guard types.isEmpty || ClipboardCapturePolicy.shouldCapture(
            types: types,
            sourceBundleID: sourceBundleID,
            disabledApps: disabledApps, recordRemote: recordRemote
        ) else { return }

        let generation = store.captureGeneration
        let previous = captureTail
        let previousRead = readTail
        let readTask = Task.detached(priority: .utility) { () -> PasteboardSnapshot? in
            _ = await previousRead?.value
            guard !Task.isCancelled else { return nil }
            return await Self.readSnapshot(
                changeCount: changeCount, sourceBundleID: sourceBundleID,
                generation: generation, disabledApps: disabledApps, recordRemote: recordRemote)
        }
        // Retain only completion, not the last snapshot and its potentially large image data
        readTail = Task { _ = await readTask.value }

        captureTail = Task { [weak self] in
            let snapshot = await withTaskCancellationHandler {
                await readTask.value
            } onCancel: {
                readTask.cancel()
            }
            await previous?.value
            guard !Task.isCancelled, let self, let snapshot,
                let (capture, kind) = await self.pipeline.classify(snapshot), !Task.isCancelled
            else { return }

            let remote = capture.sourceBundleID == ClipboardCapturePolicy.remoteType.rawValue
            guard !remote || self.settings.recordRemoteClipboard else { return }
            switch capture.content {
            case .text(let text):
                guard self.store.addText(
                    text, kind: kind, sourceBundleID: capture.sourceBundleID,
                    expectedGeneration: capture.generation) != nil else { return }
            case .image(let png):
                guard await self.store.addImage(
                    png, sourceBundleID: capture.sourceBundleID,
                    expectedGeneration: capture.generation) else { return }
            }
            if !remote { self.onItemCaptured?() }
        }
    }

    nonisolated static func readSnapshot(
        changeCount: Int, sourceBundleID: String?, generation: UInt64,
        disabledApps: [String], recordRemote: Bool, pasteboardName: NSPasteboard.Name = .general
    ) async -> PasteboardSnapshot? {
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        var source = sourceBundleID
        while !Task.isCancelled {
            let pasteboard = NSPasteboard(name: pasteboardName)
            guard pasteboard.changeCount == changeCount else { return nil }
            let types = pasteboard.types ?? []
            // Wait for the source and privacy markers before requesting any content.
            if types.isEmpty {
                guard ContinuousClock.now < deadline else { return nil }
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            guard ClipboardCapturePolicy.shouldCapture(
                types: types, sourceBundleID: source, disabledApps: disabledApps, recordRemote: recordRemote
            ) else { return nil }

            // Promised content may reveal its remote marker on a later read of the same change.
            if types.contains(ClipboardCapturePolicy.remoteType) {
                source = ClipboardCapturePolicy.remoteType.rawValue
            }
            let preferredImageTypes = [NSPasteboard.PasteboardType.png, .tiff].filter(types.contains)
            let imageTypes = preferredImageTypes + types.filter {
                !preferredImageTypes.contains($0)
                    && UTType($0.rawValue)?.conforms(to: .image) == true
            }
            guard let snapshot = readAvailableSnapshot(
                pasteboard: pasteboard, changeCount: changeCount, imageTypes: imageTypes,
                sourceBundleID: source, generation: generation
            ) else { return nil }
            if imageTypes.isEmpty || snapshot.imageData != nil { return snapshot }
            guard ContinuousClock.now < deadline else { return snapshot }
            do {
                try await Task.sleep(for: .milliseconds(100))
            } catch {
                return nil
            }
        }
        return nil
    }

    private nonisolated static func readAvailableSnapshot(
        pasteboard: NSPasteboard, changeCount: Int, imageTypes: [NSPasteboard.PasteboardType],
        sourceBundleID: String?, generation: UInt64
    ) -> PasteboardSnapshot? {
        guard !Task.isCancelled else { return nil }
        guard pasteboard.changeCount == changeCount else { return nil }
        let text = pasteboard.string(forType: .string)
        var imageData: Data?
        var imageIsPNG = false
        for type in imageTypes {
            guard !Task.isCancelled, pasteboard.changeCount == changeCount else { return nil }
            guard let data = pasteboard.data(forType: type), !data.isEmpty else { continue }
            imageData = data
            imageIsPNG = type == .png
            break
        }

        // `NSImage` understands additional browser and AppKit representations (including
        // promised data) that are not necessarily declared as a UTI conforming to `public.image`.
        if imageData == nil,
            pasteboard.canReadObject(forClasses: [NSImage.self], options: nil),
            let image = (pasteboard.readObjects(forClasses: [NSImage.self], options: nil)
                as? [NSImage])?.first,
            let tiff = image.tiffRepresentation, !tiff.isEmpty
        {
            imageData = tiff
        }
        guard !Task.isCancelled, pasteboard.changeCount == changeCount else { return nil }
        return PasteboardSnapshot(
            text: text, imageData: imageData, imageIsPNG: imageIsPNG,
            sourceBundleID: sourceBundleID, generation: generation)
    }
}

private extension ClipboardCapturePipeline {
    func classify(_ snapshot: PasteboardSnapshot) -> (ClipboardCapture, ClipboardItem.Kind)? {
        guard let capture = process(snapshot), !Task.isCancelled else { return nil }
        switch capture.content {
        case .text(let text): return (capture, ClipboardTextClassifier.kind(for: text))
        case .image: return (capture, .image)
        }
    }
}
