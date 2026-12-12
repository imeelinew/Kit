import Foundation

/// Ordered commit protocol for a paste operation. Expensive payload preparation may suspend, but
/// the clipboard is written only after permission and target readiness have both succeeded.
/// Only the payload that completed delivery can be recorded in history.
@MainActor
enum PasteTransaction {
    static func run<Payload>(
        permission: () -> Bool,
        prepare: () async -> Payload?,
        willDeliver: () -> Void,
        targetReady: () async -> Bool,
        write: (Payload) -> Bool,
        deliver: () -> Bool
    ) async -> Payload? {
        guard permission() else { return nil }
        guard let payload = await prepare(), !Task.isCancelled else { return nil }
        willDeliver()
        guard await targetReady(), !Task.isCancelled else { return nil }
        guard write(payload), deliver() else { return nil }
        return payload
    }
}
