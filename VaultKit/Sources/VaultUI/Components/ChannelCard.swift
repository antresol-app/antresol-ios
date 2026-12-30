import SwiftUI
import VaultCore

/// The lines every channel shows: «10 · Комедии», the programme on air,
/// «до 21:40» and «Далее 21:40 · Название», at `now`.
struct ChannelLines {
    var channel: Channel
    var now: Date

    var air: (now: ChannelProgram?, next: ChannelProgram?) { channel.onAir(at: now) }
    var program: ChannelProgram? { air.now }
    var label: String { L10n.channelLabel(number: channel.number, name: channel.name) }
    var title: String { program?.fullTitle ?? L10n.tvNothing }
    /// «до 21:40», nil with nothing on air.
    var until: String? { program.map { L10n.tvUntil(Self.clock($0.end)) } }
    /// «Далее 21:40 · Смешные люди · S1 E6», nil when the list has no next.
    var next: String? { air.next.map { L10n.tvNextAt(Self.clock($0.start), $0.fullTitle) } }
    var progress: Double? { program.map { $0.progress(at: now) } }

    /// VoiceOver: «10 · Комедии. Programme, до 21:40. Далее …».
    var accessibilityLabel: String {
        ([label, title + (until.map { ", " + $0 } ?? "")] + [next].compactMap { $0 }).joined(separator: ". ")
    }

    /// A programme's time on the clock, to the NEAREST minute: schedules
    /// start on odd seconds (whenever the server started), and a block at
    /// 23:50:38 reads «23:51», as its edge stands on the guide's ruler.
    static func clock(_ date: Date) -> String {
        roundedToMinute(date).formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(L10n.locale))
    }

    static func roundedToMinute(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 60).rounded() * 60)
    }
}

/// A programme's 16:9 still: the backdrop, else the poster, else a neutral
/// system fill with the `tv` glyph. Never a colour of the channel's own.
struct ProgramStill: View {
    var program: ChannelProgram?
    var radius: CGFloat = Tokens.Radius.thumb

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                if let art = program?.art {
                    RemoteImage(ref: art) { placeholder }
                } else {
                    placeholder
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Tokens.Colors.hairline, lineWidth: Tokens.Stroke.hairline))
            .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            Tokens.Colors.fill3
            Image(systemName: "tv")
                .font(Tokens.Typography.symbol)
                .foregroundStyle(Tokens.Colors.label3)
        }
    }
}

/// A channel's logo, small, in a neutral rounded 3:2 box: the image fits
/// inside with a little air, whatever its shape. The uploaded logo
/// (`Channel.logoUrl`), else — missing or not loading — `fallback` (an
/// external channel's guide icon, `Channel.logoAlt`), else with a `name` the
/// channel's initials in the same box (web ChannelLogo: every row has one,
/// so the names line up). Without a logo or a name: nothing. Decorative for
/// VoiceOver (the name is read).
struct ChannelLogo: View {
    var url: String?
    var fallback: String? = nil
    /// The channel's name: its initials when no logo loads.
    var name: String? = nil
    var height: CGFloat = Tokens.Control.channelLogo
    /// Over the picture (the live banner, the strip): a media fill.
    var onMedia = false

    /// The logos to try, in order (empty and repeated ones left out).
    static func sources(_ url: String?, _ fallback: String?) -> [String] {
        var out: [String] = []
        for u in [url, fallback].compactMap({ $0 }) where !u.isEmpty && !out.contains(u) { out.append(u) }
        return out
    }

    var body: some View {
        let refs = Self.sources(url, fallback)
        let initials = name.map { Channels.initials($0, locale: L10n.locale) }
        if !refs.isEmpty || initials != nil {
            let shape = RoundedRectangle(cornerRadius: max(Tokens.Radius.badge, height / 5), style: .continuous)
            layer(refs[...], initials: initials, shape: shape)
                .frame(width: height * 1.5, height: height)
                // a logo sits on a quiet fill (a transparent one stays legible); no outline box
                .background(refs.isEmpty ? Color.clear : (onMedia ? Tokens.Colors.mediaFill : Tokens.Colors.fill3), in: shape)
                .clipShape(shape)
                .accessibilityHidden(true)
        }
    }

    /// The generated tile of a channel without a logo: white
    /// initials on one of the avatar gradients chosen by the name, so a
    /// channel keeps its colour everywhere (`Tokens.Gradients.channel`).
    private func tile(_ initials: String) -> some View {
        Text(initials)
            .font(Tokens.Typography.channelInitials)
            .foregroundStyle(Tokens.Colors.onMedia)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, Tokens.Spacing.s1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Tokens.Gradients.channel(name ?? initials))
    }

    /// The first logo, over the next one while it loads or when it fails, the generated tile last.
    private func layer<S: Shape>(_ refs: ArraySlice<String>, initials: String?, shape: S) -> AnyView {
        guard let first = refs.first else {
            return initials.map { AnyView(tile($0)) } ?? AnyView(EmptyView())
        }
        // the image gets a little air in the box; what stands behind it fills the box
        let air = height / 8
        let rest = layer(refs.dropFirst(), initials: initials, shape: shape)
        return AnyView(RemoteImage(ref: first, contentMode: .fit, transparent: true) { rest.padding(-air) }
            .padding(air))
    }
}

/// The channel's number as a TV shows it: tabular digits, secondary.
struct ChannelNumber: View {
    var number: Int
    var current = false
    /// The list's widest number: the column is as wide as it is (so the
    /// widest starts at the list's margin), not the fixed column for «100».
    var widest: Int?
    /// The fixed column grows with the text («100» read «1…» at large sizes).
    @ScaledMetric(relativeTo: .body) private var column = Tokens.Control.channelNumberWidth

    var body: some View {
        if let widest {
            // the widest number, unseen, sizes the column; this one sits at its end
            label(String(widest))
                .hidden()
                .overlay(alignment: .trailing) { label(String(number)).fixedSize() }
                .accessibilityHidden(true)
        } else {
            label(String(number))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: column, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(Tokens.Typography.channelNumber)
            .foregroundStyle(current ? Tokens.Colors.accent : Tokens.Colors.label2)
            .lineLimit(1)
    }
}

/// A row of the channel list (a TV's channel list, Apple TV's Live, TiviMate;
/// the web's /tv row): the number, the logo (or its initials), the channel's
/// name, what is on in one line and its thin progress, and at the end the
/// programme's still when it has one. «до …» and «Далее …» live in the guide
/// and the programme's details, so a screen holds more channels.
struct ChannelListRow: View {
    var channel: Channel
    var now: Date
    /// The profile's last channel: its number is tinted, a «Последний» note.
    var isLast = false
    var wide = false
    /// On screen in the live player's list: the number tinted.
    var playing = false
    /// The programme's still at the end (not in the live player's side guide).
    var still = true
    /// The list's widest number (the live player's list): the number column fits it.
    var numberWidest: Int?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // at the accessibility text sizes the words get two lines and, in a narrow list, the still's room
        let large = typeSize.isAccessibilitySize
        let lines = ChannelLines(channel: channel, now: now)
        HStack(alignment: .center, spacing: Tokens.Spacing.s3) {
            ChannelNumber(number: channel.number, current: isLast || playing, widest: numberWidest)
            // every row has a logo (or its initials): the names line up
            ChannelLogo(url: channel.logoUrl, fallback: channel.logoAlt, name: channel.name, height: Tokens.Control.channelLogoRow)
            VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
                HStack(spacing: Tokens.Spacing.s1) {
                    Text(channel.name)
                        .font(Tokens.Typography.rowTitleStrong)
                        .foregroundStyle(Tokens.Colors.label)
                        .lineLimit(large ? 2 : 1)
                    if channel.favorite {
                        Image(systemName: "star.fill")
                            .font(Tokens.Typography.badge)
                            .foregroundStyle(Tokens.Colors.label3)
                            .accessibilityHidden(true)
                    }
                }
                Text(lines.title)
                    .font(Tokens.Typography.rowSubtitle)
                    .foregroundStyle(Tokens.Colors.label2)
                    .lineLimit(large ? 2 : 1)
                ThinProgress(value: lines.progress ?? 0)
                    .opacity(lines.progress == nil ? 0 : 1)
                    .frame(maxWidth: Tokens.Control.channelProgressWidth)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // the programme's picture only when it has one: no empty box
            if still, wide || !large, lines.program?.art != nil {
                ProgramStill(program: lines.program)
                    .frame(width: wide ? Tokens.Control.channelStillWide : Tokens.Control.channelStill)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lines.accessibilityLabel)
        .accessibilityValue((channel.favorite ? L10n.tvFavorite + ", " : "") + (isLast ? L10n.tvLastChannel : ""))
        .accessibilityAddTraits(playing ? [.isButton, .isSelected] : .isButton)
    }
}

/// The thin live progress of a programme (2 pt, the TV app's).
struct ThinProgress: View {
    var value: Double
    var onMedia = false

    var body: some View {
        Capsule()
            .fill(onMedia ? Tokens.Colors.mediaFill : Tokens.Colors.fill1)
            .frame(height: Tokens.Control.thinProgress)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule().fill(onMedia ? Tokens.Colors.onMedia : Tokens.Colors.label)
                        .frame(width: geo.size.width * min(max(value, 0), 1))
                }
            }
            .accessibilityHidden(true)
    }
}

/// Filters in a row that scrolls sideways (the Music and TV apps' library
/// filters): the selected one is the prominent glass capsule.
struct FilterChips<Value: Hashable>: View {
    var label: String
    var options: [Value]
    var selected: Value
    var title: (Value) -> String
    var select: (Value) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                GlassGroup(spacing: Tokens.Spacing.s2) {
                    HStack(spacing: Tokens.Spacing.s2) {
                        ForEach(options, id: \.self) { v in
                            chip(v).id(v)
                        }
                    }
                }
            }
            .contentMargins(.horizontal, Tokens.Spacing.gutter, for: .scrollContent)
            .scrollClipDisabled()
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
        }
        .sensoryFeedback(.selection, trigger: selected)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    @ViewBuilder private func chip(_ v: Value) -> some View {
        let on = v == selected
        let button = Button {
            Motion.run(.snappy(duration: Tokens.Duration.brisk), reduce: reduceMotion) { select(v) }
        } label: {
            Text(title(v))
                .font(Tokens.Typography.buttonSmall)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityAddTraits(on ? .isSelected : [])
        if on {
            button.foregroundStyle(Tokens.Colors.labelInverse)
                .buttonStyle(.glassProminent).tint(Tokens.Colors.label).buttonBorderShape(.capsule).controlSize(.regular)
        } else {
            button.foregroundStyle(Tokens.Colors.label)
                .buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.regular)
        }
    }
}
