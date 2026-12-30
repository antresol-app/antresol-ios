import SwiftUI

/// Where a row sits: on a page (system labels) or on media (the full
/// player's queue, white labels).
enum RowTone: Sendable {
    case page, media

    var label: Color { self == .page ? Tokens.Colors.label : Tokens.Colors.onMedia }
    var label2: Color { self == .page ? Tokens.Colors.label2 : Tokens.Colors.onMedia2 }
}

/// One row of a list: a leading slot (number, cover, bars), the title, an
/// optional second line, an optional trailing detail (a duration), an
/// accessory (the «Ещё» menu, a delete button) and a hairline under it.
/// Tracks, chapters, the queue and search songs all use it.
struct ListRow<Leading: View, Accessory: View>: View {
    var title: String
    var subtitle = ""
    var detail = ""
    /// The current item (the song playing, the current chapter): accent title.
    var highlighted = false
    var titleLines = 1
    /// Tighter vertical padding (album track lists).
    var compact = false
    var tone: RowTone = .page
    /// The player's queue (Apple Music): a smaller subtitle, and the title
    /// runs up to the accessory (no detail).
    var dense = false
    /// The hairline's leading inset; nil draws none.
    var separatorInset: CGFloat? = nil
    var accessibilityLabel: String?
    var action: (() -> Void)?
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: dense ? Tokens.Spacing.s2 : Tokens.Spacing.s3) {
            if let action {
                Button(action: action) { main.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .pointerHover(.highlight)
                    .accessibilityLabel(accessibilityLabel ?? title)
            } else {
                main.accessibilityElement(children: .combine)
            }
            accessory()
        }
        .padding(.vertical, compact ? Tokens.Spacing.s0_5 : Tokens.Spacing.s2)
        .overlay(alignment: .bottom) {
            if let separatorInset {
                RowSeparator().padding(.leading, separatorInset)
            }
        }
    }

    private var main: some View {
        HStack(spacing: Tokens.Spacing.s3) {
            leading()
            VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                Text(title)
                    .font(highlighted ? Tokens.Typography.rowTitle.weight(.semibold) : Tokens.Typography.rowTitle)
                    .foregroundStyle(highlighted ? Tokens.Colors.accent : tone.label)
                    .lineLimit(titleLines)
                    .multilineTextAlignment(.leading)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(dense ? Tokens.Typography.rowSubtitleSmall : Tokens.Typography.rowSubtitle)
                        .foregroundStyle(dense ? Tokens.Colors.vibrant : tone.label2)
                        .blendMode(dense ? .plusLighter : .normal)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: dense ? .infinity : nil, alignment: .leading)
            if !dense {
                Spacer(minLength: Tokens.Spacing.s2)
            }
            if !detail.isEmpty {
                Text(detail)
                    .font(Tokens.Typography.rowDetail)
                    .foregroundStyle(tone.label2)
            }
        }
        .frame(minHeight: Tokens.Control.minHit)
    }
}

/// The hairline between rows.
struct RowSeparator: View {
    var color = Tokens.Colors.separator

    var body: some View {
        Rectangle().fill(color).frame(height: Tokens.Stroke.hairline).accessibilityHidden(true)
    }
}

/// A chapter of an audiobook on the cover's colours, on its page and in the
/// player (Apple Podcasts). `numbered`: number (a mark on the current one),
/// title, the detail at the end (the page). Otherwise the detail is under the
/// title and the mark at the end (the player's list). Heard ones are dimmed
/// and checked. A leaf composite (snapshot `app-c-chapter-row`).
struct ChapterRow<Detail: View>: View {
    var title: String
    /// The number column; nil: the player's two-line row.
    var number: Int?
    var current: Bool
    /// It is the one being heard now (the page's speaker mark).
    var playing = false
    var heard = false
    /// The hairline under it (none in the player's chapter card).
    var separator = true
    var action: () -> Void
    /// The length, or what is left of the current chapter.
    @ViewBuilder var detail: () -> Detail

    var body: some View {
        Button(action: action) {
            HStack(spacing: number == nil ? Tokens.Spacing.s3 : separator ? Tokens.Spacing.s4 : Tokens.Spacing.s2) {
                if let number {
                    Group {
                        if current {
                            // Apple Podcasts: a wave while it sounds, dots while it waits
                            Image(systemName: playing ? "waveform" : "ellipsis").foregroundStyle(Tokens.Colors.onMedia)
                        } else {
                            Text(verbatim: "\(number)").monospacedDigit().foregroundStyle(Tokens.Colors.onMedia2)
                        }
                    }
                    .font(Tokens.Typography.rowSubtitle)
                    .frame(minWidth: Tokens.Spacing.s6)
                    name.frame(maxWidth: .infinity, alignment: .leading)
                    detailText(Tokens.Typography.rowDetail)
                } else {
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                        name
                        detailText(Tokens.Typography.rowSubtitle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if current {
                        Image(systemName: playing ? "waveform" : "ellipsis").font(Tokens.Typography.pageSubtitle)
                            .foregroundStyle(Tokens.Colors.onMedia)
                    }
                }
                if heard {
                    Image(systemName: "checkmark").font(Tokens.Typography.captionStrong).foregroundStyle(Tokens.Colors.onMedia2)
                }
            }
            .opacity(heard ? Tokens.Opacity.watched : 1)
            .padding(.vertical, separator ? Tokens.Spacing.s2 : Tokens.Spacing.s1)
            .frame(minHeight: separator ? Tokens.Control.rowHeight : Tokens.Control.cardRow)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if separator { RowSeparator().padding(.leading, number == nil ? 0 : Tokens.Spacing.s10) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.chapterAria(title, current: current))
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private var name: some View {
        Text(title)
            .font(current && playing ? Tokens.Typography.rowTitleStrong : Tokens.Typography.rowTitle)
            // in the card the other chapters are quieter than the current one
            .foregroundStyle(!separator && !current ? Tokens.Colors.onMedia2 : Tokens.Colors.onMedia)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
    }

    private func detailText(_ font: Font) -> some View {
        detail().font(font).foregroundStyle(Tokens.Colors.onMedia2)
    }
}

/// A row's cover: a small rounded square with a symbol fallback.
struct Thumbnail: View {
    var ref: String?
    var systemImage = "music.note"
    var size: CGFloat = Tokens.Control.thumb

    var body: some View {
        RemoteImage(ref: ref) {
            ZStack {
                Tokens.Colors.bgElevated
                Image(systemName: systemImage).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.label3)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.thumb, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The number column of a numbered list (tracks, chapters).
struct RowNumber: View {
    var number: Int
    var highlighted = false

    var body: some View {
        Text(verbatim: "\(number)")
            .font(Tokens.Typography.rowDetail)
            .foregroundStyle(highlighted ? Tokens.Colors.accent : Tokens.Colors.label2)
            .frame(width: Tokens.Spacing.s6)
    }
}

/// A row of a small menu or a choice list (the «Ещё» popover, the save
/// menu, the quality choices, the voice-overs' checklist): icon, title,
/// optional detail, then at the end a value («2 из 6»), a chevron (the row
/// opens a page) or a checkmark. A row with a detail line keeps
/// `Tokens.Control.rowVerticalInset` above and below its two lines. A
/// checklist's rows keep the tick's room even when unticked (`tickSpace`),
/// so a long title wraps at the same place on every row.
struct MenuRow: View {
    var title: String
    var systemImage: String?
    var detail: String?
    var checked = false
    var destructive = false
    /// A row that shows its choice in its own face (the reader's fonts).
    var titleFont = Tokens.Typography.body
    /// The current choice at the end of the row, before its chevron («2 из 6»).
    var value: String?
    /// The row opens a page of its own.
    var chevron = false
    /// A checklist row: the tick's room is kept when unticked.
    var tickSpace = false
    /// A checklist's long names wrap in full (never cut by the row's height).
    var wraps = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.Spacing.s3) {
                if let systemImage {
                    Image(systemName: systemImage).frame(width: Tokens.Spacing.s6)
                }
                VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                    Text(title).font(titleFont)
                        .fixedSize(horizontal: false, vertical: wraps)
                    if let detail {
                        Text(detail).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.label2)
                            .fixedSize(horizontal: false, vertical: wraps)
                    }
                }
                Spacer(minLength: 0)
                if let value {
                    Text(value).font(Tokens.Typography.body.monospacedDigit()).foregroundStyle(Tokens.Colors.label2)
                        .lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(Tokens.Typography.body.weight(.semibold))
                        .foregroundStyle(Tokens.Colors.label3)
                        .accessibilityHidden(true)
                }
                if checked || tickSpace {
                    Image(systemName: "checkmark")
                        .font(Tokens.Typography.body.weight(.semibold))
                        .foregroundStyle(Tokens.Colors.accent)
                        .opacity(checked ? 1 : 0)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(destructive ? Tokens.Colors.red : Tokens.Colors.label)
            .padding(.horizontal, Tokens.Spacing.s4)
            .padding(.vertical, detail == nil ? 0 : Tokens.Control.rowVerticalInset)
            .frame(maxWidth: .infinity, minHeight: Tokens.Control.minHit, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerHover(.highlight)
        .accessibilityValue(value ?? "")
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}
