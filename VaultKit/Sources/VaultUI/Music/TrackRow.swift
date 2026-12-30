import SwiftUI
import VaultCore

/// One song in a list (web TrackList.tsx). The `album` variant shows the
/// track number (bars on the one playing) and the artist only when it
/// differs from the album's; the `songs` variant (playlists, «Песни»,
/// «Избранное», an artist's top songs) shows a small cover and a second
/// line. The trailing slot holds the song's «Ещё» menu; `menu` adds the
/// same items as a context menu. A leaf composite (snapshot `app-c-track-row`).
struct TrackRow<Trailing: View>: View {
    enum Second: Sendable { case artist, album, both }
    enum Variant: Sendable {
        case album
        case songs(Second)
    }

    var track: TrackDTO
    var number: Int
    var variant: Variant
    var albumArtist: String
    var current: Bool
    var playing: Bool
    /// The song's menu on a long press / right click (the «Ещё» items);
    /// nil in snapshots.
    var menu: SongMenuContext? = nil
    var onPlay: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    /// The second line (TrackList.tsx `second`).
    static func secondLine(_ t: TrackDTO, variant: Variant, albumArtist: String) -> String {
        switch variant {
        case .songs(.both): [t.artist, t.album].filter { !$0.isEmpty }.joined(separator: " · ")
        case .songs(.album): t.album
        case .songs(.artist): t.artist
        case .album: t.artist != albumArtist ? t.artist : ""
        }
    }

    var body: some View {
        if let menu {
            row.contextMenu { SongMenuItems(song: track, hide: menu.hide, model: menu.model) }
        } else {
            row
        }
    }

    private var row: some View {
        ListRow(title: track.title, subtitle: Self.secondLine(track, variant: variant, albumArtist: albumArtist),
                detail: track.durationMs > 0 ? L10n.clock(Double(track.durationMs) / 1000) : "",
                highlighted: current, compact: !isSongs, separatorInset: isSongs ? Tokens.Control.thumb + Tokens.Spacing.s3 : Tokens.Spacing.s6 + Tokens.Spacing.s3,
                accessibilityLabel: L10n.trackAria(track.title, current: current), action: onPlay) {
            leading
        } accessory: {
            trailing()
        }
    }

    private var isSongs: Bool {
        if case .songs = variant { return true }
        return false
    }

    @ViewBuilder private var leading: some View {
        if isSongs {
            Thumbnail(ref: track.cover)
                .overlay {
                    if current {
                        NowPlayingBars(playing: playing)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Tokens.Colors.scrim, in: RoundedRectangle(cornerRadius: Tokens.Radius.thumb, style: .continuous))
                    }
                }
        } else if current {
            NowPlayingBars(playing: playing).frame(width: Tokens.Spacing.s6)
        } else {
            RowNumber(number: number)
        }
    }
}

/// The three bars beside the song that plays (still while paused).
struct NowPlayingBars: View {
    var playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.12, paused: !playing || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: Tokens.Spacing.s0_5) {
                ForEach(0..<3, id: \.self) { i in
                    let h = playing && !reduceMotion ? 0.35 + 0.65 * abs(sin(t * 4 + Double(i) * 1.3)) : [0.5, 0.9, 0.65][i]
                    Capsule().fill(Tokens.Colors.accent).frame(width: Tokens.Control.equalizerBar, height: Tokens.Control.equalizerHeight * h)
                }
            }
            .frame(width: Tokens.Control.equalizerWidth, height: Tokens.Control.equalizerHeight, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// The «Ещё» glyph (the trigger of `SongMenu`, and its stand-in in snapshots).
struct SongMenuLabel: View {
    var body: some View {
        Image(systemName: "ellipsis")
            .font(Tokens.Typography.body.weight(.semibold))
            .foregroundStyle(Tokens.Colors.label2)
            .frame(width: Tokens.Control.minHit, height: Tokens.Control.minHit)
            .contentShape(Rectangle())
            .accessibilityLabel(L10n.more)
    }
}
