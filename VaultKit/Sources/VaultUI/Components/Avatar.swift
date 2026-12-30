import SwiftUI
import VaultCore

/// A circular avatar like the web's Avatar (web/src/components/Avatar.tsx):
/// the profile's photo when it has one, over its initial on the `grad-N`
/// gradient, which shows while the photo loads, when it fails and when there
/// is none. The photo comes through `RemoteImage` (the URLCache on disk, the
/// decoded memory cache); its address carries the upload's version, so a
/// changed photo is a new address.
public struct Avatar: View {
    var name: String
    var avatar: String
    var photo: String?
    var size: CGFloat

    public init(name: String, avatar: String, photo: String? = nil, size: CGFloat = 32) {
        self.name = name
        self.avatar = avatar
        self.photo = photo
        self.size = size
    }

    private var initial: String {
        let first = name.trimmingCharacters(in: .whitespaces).first.map(String.init) ?? "?"
        return first.uppercased(with: L10n.locale)
    }

    public var body: some View {
        Circle()
            .fill(Tokens.Gradients.avatar(avatar))
            .frame(width: size, height: size)
            .overlay {
                Text(initial)
                    .font(.system(size: (size * 0.42).rounded(), weight: .semibold, design: .rounded))
                    .foregroundStyle(Tokens.Colors.onMedia)
                    .shadow(color: Tokens.Colors.glyphShadow, radius: Tokens.Shadow.textY, y: Tokens.Shadow.textY)
            }
            .overlay {
                if let photo, !photo.isEmpty {
                    RemoteImage(ref: photo) { Color.clear }
                        .frame(width: size, height: size)
                        .clipShape(Circle())
                }
            }
            .accessibilityHidden(true)
    }
}

/// One profile in «Кто смотрит?»: avatar, lock badge, name.
public struct ProfileTile: View {
    var profile: ProfileSummary
    var size: CGFloat

    public init(profile: ProfileSummary, size: CGFloat) {
        self.profile = profile
        self.size = size
    }

    public var body: some View {
        VStack(spacing: Tokens.Spacing.s3) {
            Avatar(name: profile.name, avatar: profile.avatar, photo: profile.photo, size: size)
                .overlay(alignment: .bottomTrailing) {
                    if profile.hasPassword {
                        Image(systemName: "lock.fill")
                            .font(.system(size: size * 0.16, weight: .semibold))
                            .foregroundStyle(Tokens.Colors.label)
                            .frame(width: size * 0.32, height: size * 0.32)
                            .background(Tokens.Colors.badgeScrim, in: Circle())
                    }
                }
            Text(profile.name)
                .font(Tokens.Typography.icon)
                .foregroundStyle(Tokens.Colors.label)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                // the tile is as wide as its avatar: a long name takes a second line, then shrinks a little
                .minimumScaleFactor(0.8)
        }
        .frame(width: size + Tokens.Spacing.s4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(profile.name + (profile.hasPassword ? L10n.withPassword : ""))
    }
}

/// Profiles side by side (a leaf composite for snapshots and the picker).
public struct AvatarRow: View {
    var profiles: [ProfileSummary]
    var size: CGFloat
    var onSelect: ((ProfileSummary) -> Void)?

    public init(profiles: [ProfileSummary], size: CGFloat, onSelect: ((ProfileSummary) -> Void)? = nil) {
        self.profiles = profiles
        self.size = size
        self.onSelect = onSelect
    }

    public var body: some View {
        HStack(alignment: .top, spacing: Tokens.Spacing.s6) {
            ForEach(profiles) { p in
                if let onSelect {
                    Button { onSelect(p) } label: { ProfileTile(profile: p, size: size) }
                        .buttonStyle(.plain)
                } else {
                    ProfileTile(profile: p, size: size)
                }
            }
        }
    }
}

/// «Кто смотрит?»'s profiles: a centred grid that wraps, every one on screen
/// (the TV app's and Netflix's pickers). One or two profiles sit side by side,
/// four make two rows of two, otherwise rows of three on a phone (more where
/// the window is wider); the avatars shrink to fit three across a 375-pt phone.
/// A last row that is not full is centred.
struct ProfileGrid: View {
    var profiles: [ProfileSummary]
    /// The largest avatar (the size class's).
    var size: CGFloat
    var onSelect: (ProfileSummary) -> Void
    @State private var width: CGFloat = 0

    private var spacing: CGFloat { Tokens.Spacing.s6 }

    /// How many in a row: all of one to three, two rows of two for four,
    /// else three (more where the window fits more).
    static func columns(count: Int, fits: Int) -> Int {
        if count <= 3 { return max(count, 1) }
        if count == 4 { return 2 }
        return max(3, min(count, fits))
    }

    var body: some View {
        let fits = Int((width + spacing) / (size + Tokens.Spacing.s4 + spacing))
        let cols = Self.columns(count: profiles.count, fits: fits)
        // three across a narrow phone: the avatar gives way, the gaps stay
        let fitted = width > 0 ? min(size, (width - CGFloat(cols - 1) * spacing) / CGFloat(cols) - Tokens.Spacing.s4) : size
        let rows = stride(from: 0, to: profiles.count, by: cols).map { Array(profiles[$0..<min($0 + cols, profiles.count)]) }
        VStack(spacing: Tokens.Spacing.s6) {
            ForEach(rows, id: \.first?.id) { row in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(row) { p in
                        Button { onSelect(p) } label: { ProfileTile(profile: p, size: fitted) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }
}
