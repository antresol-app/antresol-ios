import AppKit
import SwiftUI
import Testing
@testable import VaultUI

/// SwiftUI resolves text colours off the main thread (iOS 27 crashed in
/// «Switch Profile»): the Increase Contrast colours must resolve anywhere.
@Suite struct TokensThreadingTests {
    @MainActor @Test func contrastColoursResolveOffTheMainThread() async {
        let colour = Tokens.Colors.label2
        let alpha = await Task.detached {
            NSColor(colour).usingColorSpace(.sRGB)?.alphaComponent ?? -1
        }.value
        #expect(alpha > 0)
    }
}
