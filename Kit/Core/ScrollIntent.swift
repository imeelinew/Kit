import Foundation

/// A shelf scroll request: reset and follow need distinct scroll ops on the horizontal card
/// collection view, so the caller states its intent explicitly.
struct ScrollIntent: Equatable {
    enum Kind: Equatable {
        /// Reset: scroll back to the leading edge (first card at offset 0).
        case leading
        /// Keyboard nav: minimal scroll-to-visible, leaving an already-visible card in place.
        case follow
    }

    var kind: Kind
    /// Distinguishes back-to-back intents of the same kind so `onChange` still fires.
    var nonce = UUID()
}
