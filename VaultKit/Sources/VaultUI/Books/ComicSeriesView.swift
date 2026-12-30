import SwiftUI
import VaultCore

/// The comic series page's words (web ComicSeries.tsx).
enum ComicSeriesText {
    /// A volume counts as read from this share on (the server's «прочитано»).
    static let read = 0.98

    /// The volume to open and whether it continues: the last one started and
    /// not finished; else the one after the last finished; else the first.
    static func nextVolume(_ volumes: [VolumeCard]) -> (volume: VolumeCard, resume: Bool)? {
        guard !volumes.isEmpty else { return nil }
        if let started = volumes.last(where: { $0.progress > 0 && $0.progress < read }) { return (started, true) }
        if let last = volumes.lastIndex(where: { $0.progress >= read }), last + 1 < volumes.count {
            return (volumes[last + 1], true)
        }
        return (volumes[0], false)
    }

    /// «Продолжить · Том 3» / «Читать»; nil without volumes.
    static func primaryLabel(_ b: BookDetail) -> String? {
        guard let next = nextVolume(b.volumes) else { return nil }
        return next.resume ? L10n.continueVolume(volumeName(next.volume)) : L10n.read
    }

    /// «Том 3» (the subtitle), else the title.
    static func volumeName(_ v: VolumeCard) -> String { v.subtitle.isEmpty ? v.title : v.subtitle }

    /// «Прочитано», «34%» or «180 страниц».
    static func volumeMeta(_ v: VolumeCard) -> String {
        if v.progress >= read { return L10n.readFraction }
        let pct = Int((min(1, max(0, v.progress)) * 100).rounded())
        if pct > 0 { return L10n.percent(pct) }
        return v.pages > 0 ? L10n.pagesCount(v.pages) : ""
    }

    /// «Манга» (right to left) or «Комикс».
    static func eyebrow(_ b: BookDetail) -> String { b.direction == "ltr" ? L10n.kindComic : L10n.kindManga }

    /// «12 томов · 2019».
    static func meta(_ b: BookDetail) -> String {
        [L10n.volumesCount(b.volumes.count), b.year > 0 ? String(b.year) : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// A volume of a series: the cover with a read bar (a read one is dimmed with
/// the eye instead), «Том 3», and «Прочитано» / «34%» / «180 страниц». A leaf composite (snapshot `app-c-volume-card`).
struct VolumeTile: View {
    var volume: VolumeCard

    private var percent: Int { Int((min(1, max(0, volume.progress)) * 100).rounded()) }
    private var read: Bool { volume.progress >= ComicSeriesText.read }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
            let shape = RoundedRectangle(cornerRadius: Tokens.Radius.cardSmall, style: .continuous)
            Color.clear
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                    RemoteImage(ref: volume.poster.isEmpty ? nil : volume.poster) {
                        CardFallback(title: ComicSeriesText.volumeName(volume), showTitle: false)
                    }
                    // a read volume is dimmed and marked, as a watched card is
                    .opacity(read ? Tokens.Opacity.watched : 1)
                }
                .watchedMark(read)
                .overlay(alignment: .bottom) {
                    if percent > 0 && !read {
                        ProgressBar(value: volume.progress)
                            .padding(.horizontal, Tokens.Spacing.s2)
                            .padding(.bottom, Tokens.Spacing.s2)
                    }
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(Tokens.Colors.hairline, lineWidth: Tokens.Stroke.hairline))
            VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                Text(ComicSeriesText.volumeName(volume))
                    .font(Tokens.Typography.cardTitle)
                    .foregroundStyle(Tokens.Colors.label)
                    .lineLimit(1)
                let meta = ComicSeriesText.volumeMeta(volume)
                if !meta.isEmpty {
                    Text(meta)
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(read ? Tokens.Colors.green : Tokens.Colors.label2)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Tokens.Spacing.s0_5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([ComicSeriesText.volumeName(volume), ComicSeriesText.volumeMeta(volume)].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}

/// A manga or comic series (web ComicSeries.tsx): the cover, «Манга» /
/// «Комикс», title, authors, «N томов», «Читать» / «Продолжить · Том 3»,
/// «Хочу прочитать» ↔ «В списке», «На это устройство», the description,
/// then «Тома» as a grid of covers. A volume opens in the reader.
///
/// `BookDetailView` loads the series and owns «Хочу прочитать» (`busy`,
/// `problem`, `onWant`).
struct ComicSeriesView: View {
    var book: BookDetail
    var model: AppModel
    var family: FamilyModel
    var compact: Bool
    var busy: Bool
    var problem: String?
    var onWant: () -> Void

    private let columns = Tokens.Card.columns(Tokens.Card.volumeGrid)

    var body: some View { content(book) }

    private func content(_ b: BookDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
                header(b)
                if !b.volumes.isEmpty {
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                        SectionHeader(L10n.volumes)
                        LazyVGrid(columns: columns, alignment: .leading, spacing: Tokens.Spacing.s5) {
                            ForEach(b.volumes) { v in
                                Button { model.perform(.read(bookId: v.id)) } label: { VolumeTile(volume: v) }
                                    .buttonStyle(CardButtonStyle())
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(L10n.volumes)
                }
            }
            .frame(maxWidth: Tokens.Control.readableWidth, alignment: .leading)
            .padding(.horizontal, Tokens.Spacing.gutter)
            .padding(.vertical, Tokens.Spacing.s4)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }

    private func header(_ b: BookDetail) -> some View {
        BookPageHeader(poster: b.card.poster, title: b.card.title, compact: compact) { info(b, alignment: $0) }
    }

    private func info(_ b: BookDetail, alignment: HorizontalAlignment) -> some View {
        let next = ComicSeriesText.nextVolume(b.volumes)
        let label = ComicSeriesText.primaryLabel(b)
        return VStack(alignment: alignment, spacing: Tokens.Spacing.s4) {
            PageTitleBlock(eyebrow: ComicSeriesText.eyebrow(b), title: b.card.title, subtitle: b.authors.joined(separator: ", "),
                           lines: [ComicSeriesText.meta(b)], alignment: alignment)
            BookActions(primary: next.flatMap { n in label.map { ($0, "book", { model.perform(.read(bookId: n.volume.id)) }) } },
                        alignment: alignment) {
                WantButton(want: b.want, action: onWant)
                    .disabled(busy || model.isOffline)
                if !b.volumes.isEmpty {
                    ItemSaveButton(model: model, request: .book(b), style: .tile)
                }
            }
            if let problem {
                Text(problem).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.red)
            }
            FamilySection(family: family, model: model, title: b.card.title, kind: .comic, alignment: alignment) { m in
                model.perform(.read(bookId: m.itemId))
            }
            if !b.description.isEmpty {
                Text(b.description)
                    .font(Tokens.Typography.body)
                    .foregroundStyle(Tokens.Colors.label2)
                    .multilineTextAlignment(alignment == .center ? .center : .leading)
                    .frame(maxWidth: Tokens.Control.textWidth, alignment: alignment == .center ? .center : .leading)
            }
        }
    }
}
