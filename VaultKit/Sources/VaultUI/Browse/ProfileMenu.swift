import SwiftUI
import VaultCore

/// The avatar's menu (web ProfileMenu.tsx), a native SwiftUI `Menu` as iOS 26
/// draws it: the profile as its first row (AccountMenuHeader: avatar, name,
/// role; it opens «Настройки»), then «Загрузки», «Мои запросы» (a kid who may
/// ask), «Настройки» (SettingsSheet: «Просмотр», «Язык интерфейса», «Адрес вне
/// дома», «О приложении» on one screen), «Войти на телевизоре» (PairTVSheet:
/// approve a TV's QR sign-in), and «Сменить профиль» last, a group of its own.
/// No way into the server's web UI: that lives in the browser.
struct ProfileMenu: View {
    enum Item: Hashable, CaseIterable {
        case downloads, requests, settings, pairTV, switchProfile

        var title: String {
            switch self {
            case .downloads: L10n.downloadsTitle
            case .requests: L10n.myRequests
            case .settings: L10n.settings
            case .pairTV: L10n.pairTV
            case .switchProfile: L10n.switchProfile
            }
        }

        var systemImage: String {
            switch self {
            case .downloads: "arrow.down.circle"
            case .requests: "paperplane"
            case .settings: "gearshape"
            case .pairTV: "qrcode.viewfinder"
            case .switchProfile: "person.2"
            }
        }
    }

    /// The rows of `u`'s menu (everyone's: a kid's settings hold the channel order, not the sound);
    /// «Мои запросы» only for a kid who may ask.
    static func items(for u: User, canRequest: Bool = false) -> [Item] {
        Item.allCases.filter { $0 != .requests || (u.isKid && canRequest) }
    }

    static func roleLabel(_ u: User) -> String {
        if u.isAdmin { return L10n.roleAdmin }
        if u.isKid { return L10n.roleKid }
        return L10n.roleProfile
    }

    @Bindable var model: AppModel
    var user: User
    /// The avatar drawn for the first row (MenuAvatar).
    var avatar: Image?

    var body: some View {
        let items = Self.items(for: user, canRequest: model.canRequest)
        Section {
            AccountMenuHeader(name: user.name, role: Self.roleLabel(user), avatar: avatar) { run(.settings) }
        }
        Section {
            ForEach(items.filter { $0 != .switchProfile }, id: \.self) { item in
                Button(item.title, systemImage: item.systemImage) { run(item) }
            }
        }
        if items.contains(.switchProfile) {
            Section {
                Button(Item.switchProfile.title, systemImage: Item.switchProfile.systemImage) { run(.switchProfile) }
            }
        }
    }

    private func run(_ item: Item) {
        switch item {
        case .downloads: model.open(.downloads)
        case .requests: model.open(.myRequests)
        case .settings: model.settingsOpen = true
        case .pairTV: model.pairTVOpen = true
        case .switchProfile: Task { await model.switchProfile() }
        }
    }
}

/// The avatar button in the toolbar: a native menu (ProfileMenu) that grows
/// out of it, as an iOS 26 toolbar menu does.
struct ProfileMenuButton: View {
    @Bindable var model: AppModel

    var body: some View {
        if let me = model.me {
            ProfileMenuHost(model: model, me: me) {
                Avatar(name: me.name, avatar: me.avatar, photo: me.photo, size: Tokens.Control.avatarToolbar)
            }
            .avatarButtonStyle()
        }
    }
}

/// The foot of iPad's sidebar, as in the TV app: the avatar and the name, the same menu.
struct SidebarProfile: View {
    @Bindable var model: AppModel

    var body: some View {
        if let me = model.me {
            ProfileMenuHost(model: model, me: me) {
                HStack(spacing: Tokens.Spacing.s3) {
                    Avatar(name: me.name, avatar: me.avatar, photo: me.photo, size: Tokens.Control.avatarToolbar)
                    Text(me.name)
                        .font(Tokens.Typography.body)
                        .foregroundStyle(Tokens.Colors.label)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: Tokens.Control.minHit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Tokens.Spacing.s4)
            .padding(.bottom, Tokens.Spacing.s2)
        }
    }
}

/// The profile's menu on whatever opens it.
private struct ProfileMenuHost<Opener: View>: View {
    @Bindable var model: AppModel
    var me: Me
    @ViewBuilder var opener: Opener
    @Environment(\.apiClient) private var api
    @Environment(\.displayScale) private var scale
    @State private var photo: Image?

    var body: some View {
            Menu {
                ProfileMenu(model: model, user: me.user,
                            avatar: MenuAvatar.image(name: me.name, avatar: me.avatar, photo: photo, scale: scale))
            } label: {
                opener
            }
            // symbols in the label's colour, as a system menu draws them (not the app's accent)
            .tint(Tokens.Colors.label)
            .accessibilityLabel(L10n.profileAria(me.name))
            .task(id: me.photo) { photo = await MenuAvatar.loadPhoto(me.photo, api: api, scale: scale) }
    }
}
