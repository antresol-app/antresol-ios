import SwiftUI
import VaultCore

/// The first row of an account menu (the avatar's menu), for a native SwiftUI
/// `Menu`: the profile's avatar where a row's symbol stands, its name, its
/// role as the row's subtitle — how iOS 26 draws a person in a menu (Apple's
/// account menus). A native menu row cannot hold a view, only text and an
/// image, so the avatar is drawn into an image (`MenuAvatar`). The row is a
/// button: it opens the profile's settings, as an account's own row does.
public struct AccountMenuHeader: View {
    var name: String
    var role: String
    var avatar: Image?
    var action: () -> Void

    public init(name: String, role: String, avatar: Image?, action: @escaping () -> Void) {
        self.name = name
        self.role = role
        self.avatar = avatar
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(name)
            Text(role)
            if let avatar { avatar }
        }
    }
}

/// A profile's avatar as an image for a native menu row: Avatar's circle (the
/// `grad-N` gradient and the initial) with the photo over it once it has
/// loaded (`photo`, from `MenuAvatar.loadPhoto`), drawn at the display's scale.
@MainActor
public enum MenuAvatar {
    public static func image(name: String, avatar: String, photo: Image? = nil,
                             size: CGFloat = Tokens.Control.avatarMenu, scale: CGFloat) -> Image? {
        let view = Avatar(name: name, avatar: avatar, size: size)
            .overlay {
                if let photo {
                    photo.resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
                }
            }
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let cg = renderer.cgImage else { return nil }
        // the photo's own colours, never tinted like a symbol
        return Image(decorative: cg, scale: scale).renderingMode(.original)
    }

    /// The profile's photo through the artwork cache, sized for the menu row.
    static func loadPhoto(_ ref: String?, api: APIClient?, scale: CGFloat,
                          size: CGFloat = Tokens.Control.avatarMenu) async -> Image? {
        guard let ref, !ref.isEmpty, let api else { return nil }
        let request = ArtworkPipeline.Request(source: .remote(api, ref),
                                              frame: ArtworkPipeline.bucket(CGSize(width: size, height: size), scale: scale),
                                              fill: true)
        return await ArtworkPipeline.shared.image(request)
    }
}
