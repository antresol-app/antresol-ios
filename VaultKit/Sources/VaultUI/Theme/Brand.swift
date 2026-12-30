import SwiftUI

/// The user-facing product name and tagline (the repo, modules and bundle IDs
/// keep "Vault"). Display strings go through here.
public enum Brand {
    public nonisolated static let name = "Antresol"
}

extension Tokens {
    /// The Antresol identity «Дом»: a glass house with a play on a violet tile.
    /// Mirrors the core's web/src/design/tokens.css and App/AppIcon.icon.
    public enum Identity {
        /// The icon tile's diagonal gradient, top-leading to bottom-trailing.
        public static let tileTop = Color(hex: 0x3A1C8C)
        public static let tileBottom = Color(hex: 0x9B2FC9)
        /// The house and play shadows (deep violet).
        public static let shadow = Color(hex: 0x14062E)
    }
}
