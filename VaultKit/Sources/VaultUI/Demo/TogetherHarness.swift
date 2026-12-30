#if DEBUG && os(iOS)
import SwiftUI
import VaultCore

/// Demo route `together-ui`: the together capsule with the balance card open over a busy picture, live (Liquid
/// Glass is drawn only on a device or a simulator, never by the snapshot renderer).
struct TogetherHarness: View {
    /// `-TogetherBalance <0…1>`: where the slider starts (the ends, to check the marks against the thumb's stops).
    @State private var balance = UserDefaults.standard.object(forKey: "TogetherBalance").map { _ in
        UserDefaults.standard.double(forKey: "TogetherBalance")
    } ?? TogetherBalance.defaultValue
    @State private var open = true

    private static let everyone = [
        TogetherMember(id: 1, name: "Maria", avatar: "grad-1", status: "joined"),
        TogetherMember(id: 2, name: "Sasha", avatar: "grad-2", status: "joined"),
        TogetherMember(id: 3, name: "Pavel", avatar: "grad-3", status: "joined"),
        TogetherMember(id: 4, name: "Liza", avatar: "grad-4", status: "joined"),
        TogetherMember(id: 5, name: "Kostya", avatar: "grad-1", status: "invited"),
        TogetherMember(id: 6, name: "Granny", avatar: "grad-2", status: "joined"),
    ]

    /// `-TogetherMembers <n>`: how many are in (3); `-TogetherOffline 1`: the room is lost.
    private static var members: [TogetherMember] {
        let n = UserDefaults.standard.integer(forKey: "TogetherMembers")
        return Array(everyone.prefix(n > 0 ? n : 3))
    }

    var body: some View {
        ZStack(alignment: .top) {
            picture.ignoresSafeArea()
            TogetherCapsule(members: Self.members, speaking: [1], micOn: true, micDenied: false,
                            offline: UserDefaults.standard.bool(forKey: "TogetherOffline"), soundOpen: open,
                            balance: $balance, onSound: { open.toggle() }, onMic: {}, onReact: {}, onLeave: {})
                .padding(.top, Tokens.Spacing.s4)
                .padding(.horizontal, TogetherCapsule.inset)
        }
        .motion(.easeInOut(duration: Tokens.Duration.quick), value: open)
        .task {
            // `-TogetherToggle 1`: the card opens and closes every 1.5 s (to watch it grow out of the capsule)
            guard UserDefaults.standard.bool(forKey: "TogetherToggle") else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                open.toggle()
            }
        }
    }

    /// `-TogetherPlain 1`: one flat colour instead of the picture (for measuring edges in a screenshot).
    private var plain: Bool { UserDefaults.standard.bool(forKey: "TogetherPlain") }

    @ViewBuilder private var picture: some View {
        if plain { Tokens.Colors.accent } else { photo }
    }

    private var photo: some View {
        GeometryReader { geo in
            Group {
                if let url = DemoData.directory?.appending(path: "images/0772079ebcd3b1600f6711bc856a7ad72ad069cb.jpg"),
                   let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
    }
}
#endif
