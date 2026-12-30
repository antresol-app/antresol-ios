import SwiftUI
import VaultCore

/// The invitation's banner at the top of a screen while the app is open (the main screen's, and the player's:
/// the player is a cover of its own). «Смотреть» comes in, «Позже» only hides it.
struct TogetherInvitationLayer: View {
    var model: AppModel

    var body: some View {
        VStack {
            if let asked = model.togetherInvitation {
                TogetherBanner(from: asked.from, title: asked.title,
                               onWatch: { Task { await model.joinTogether(id: asked.sessionId) } },
                               onLater: { model.hideTogetherInvitation() })
                    .padding(.horizontal, Tokens.Spacing.s4)
                    .padding(.top, Tokens.Spacing.s2)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .motion(.easeInOut(duration: Tokens.Duration.standard), value: model.togetherInvitation)
        .allowsHitTesting(model.togetherInvitation != nil)
    }
}
