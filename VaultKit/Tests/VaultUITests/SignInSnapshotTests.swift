import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

@MainActor
@Suite(.serialized) struct SignInSnapshotTests {
    @Test func avatarRow() throws {
        let profiles = try DemoData.decode([ProfileSummary].self, "profiles")
        #expect(profiles.count >= 2)
        try SnapshotSupport.snapshot("avatar-row", AvatarRow(profiles: profiles, size: 96).padding(24), width: 480)
    }

    @Test func glassStyles() throws {
        let view = ZStack(alignment: .top) {
            LinearGradient(colors: [Tokens.Colors.accent, Tokens.Colors.red], startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: Tokens.Spacing.s4) {
                Text(L10n.connect)
                    .font(.headline)
                    .foregroundStyle(Tokens.Colors.label)
                    .padding(Tokens.Spacing.s4)
                    .glass(in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                Text(L10n.retry)
                    .font(.headline)
                    .foregroundStyle(Tokens.Colors.label)
                    .padding(Tokens.Spacing.s4)
                    .glass(in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                ActionButton(L10n.signIn, role: .accent, size: .compact) {}
            }
            .padding(Tokens.Spacing.s6)
        }
        .frame(height: 140)
        try SnapshotSupport.snapshot("glass-styles", view, width: 480)
    }

    /// The bar over a scrolled form hides what goes under it from edge to edge,
    /// with the mark alone (the first launch) as with a back button.
    @Test(arguments: [false, true]) func topBarCoversTheWholeWidth(_ hasBack: Bool) throws {
        let bar = FormTopBar(showsLogo: true, back: hasBack ? {} : nil).frame(maxWidth: .infinity).background(Color.white)
        let image = try SnapshotSupport.render(bar, width: 390, scale: 1)
        let pixels = SnapshotSupport.rgba(image)
        for x in [2, 100, 387] {
            let i = (image.height / 2 * image.width + x) * 4
            #expect(pixels[i] < 40, "x \(x): the page shows through")
        }
    }

    @Test func blockedMessage() throws {
        let view = EmptyStateView(message: L10n.remotePasswordless, retryTitle: L10n.retry, systemImage: "lock") {}
            .padding(.vertical, Tokens.Spacing.s8)
        try SnapshotSupport.snapshot("blocked-message", view, width: 390)
    }

    @Test func snapshotChecksCatchProblems() throws {
        let yellow = ImageRenderer(content: Color(red: 1, green: 0.8, blue: 0).frame(width: 40, height: 40))
        let y = SnapshotSupport.analyse(try #require(yellow.cgImage))
        #expect(y.placeholderFraction > 0.9)

        let emptyTop = ImageRenderer(content: VStack(spacing: 0) {
            Color.black.frame(height: 30)
            Color.white.frame(height: 10)
        }.frame(width: 40))
        let e = SnapshotSupport.analyse(try #require(emptyTop.cgImage))
        #expect(!e.topHasContent)
    }
}
