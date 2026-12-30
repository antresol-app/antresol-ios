import SwiftUI
import Testing
@testable import VaultUI

/// The whole component palette (the demo route `components`) as one tall
/// snapshot, `app-c-components`: the page to review the design system on.
@MainActor
@Suite(.serialized) struct ComponentsSnapshotTests {
    @Test func catalogue() throws {
        let view = ComponentsCatalogContent()
            .padding(Tokens.Spacing.gutter)
        try SnapshotSupport.snapshot("components", view, width: 402)
    }

    @Test func featureRows() throws {
        let view = ComponentsCatalogRows()
            .padding(Tokens.Spacing.gutter)
        try SnapshotSupport.snapshot("components-rows", view, width: 402)
    }
}
