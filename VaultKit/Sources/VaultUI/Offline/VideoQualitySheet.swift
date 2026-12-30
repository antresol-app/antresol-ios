import SwiftUI
import VaultCore

/// The quality choices of a device copy: the player menu's («Авто» first).
enum VideoQualityText {
    struct Choice: Identifiable, Equatable {
        var id: String
        var title: String
        var detail: String?
    }

    static var choices: [Choice] {
        TrackLabels.qualities.map { q in
            Choice(id: q, title: TrackLabels.qualityName(q), detail: nil)
        }
    }

    /// The row that is the default: with «Экономия трафика» on, 480p (the copy is made small unless another is
    /// picked); none otherwise. Every row still saves on a tap.
    static func preselected(dataSaver: Bool) -> String? {
        dataSaver ? DataSaver.quality : nil
    }

    /// The row's own detail line; the saver's row is marked as the default.
    static func detail(_ choice: Choice, dataSaver: Bool) -> String? {
        choice.id == preselected(dataSaver: dataSaver) ? L10n.dataSaverDefault : choice.detail
    }

    /// What the server makes the copy at: «Авто · 720p», «480p».
    static func applied(_ info: QualityInfo) -> String {
        TrackLabels.qualityPill(info.selected, info: info)
    }
}

/// «Сохранить офлайн» on a movie or an episode: the copy's quality first.
/// A tap on a quality saves at it and closes, so every row wears the same
/// download arrow (a ✓ would say it was saved already). With «Экономия
/// трафика» on, 480p reads as the default («По умолчанию»)
/// and VoiceOver hears it selected; the others stay a tap away. The quality
/// the server then applies shows on the save button's menu and the download
/// row while the copy is made. It opens tall enough for every row
/// (`fittedSheet`), still pullable to full height.
struct VideoQualitySheet: View {
    var title: String
    /// «Экономия трафика» is on: 480p is the default, and says so.
    var dataSaver = false
    var onSave: (String) -> Void
    var onCancel: () -> Void

    private var preselected: String? { VideoQualityText.preselected(dataSaver: dataSaver) }

    var body: some View {
        SheetChrome(title: L10n.quality, subtitle: title, onCancel: onCancel) {
            List {
                Section {
                    ForEach(VideoQualityText.choices) { choice in
                        Button { onSave(choice.id) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
                                    Text(choice.title).foregroundStyle(Tokens.Colors.label)
                                    if let d = VideoQualityText.detail(choice, dataSaver: dataSaver) {
                                        Text(d).font(Tokens.Typography.meta).foregroundStyle(Tokens.Colors.label2)
                                    }
                                }
                                Spacer()
                                Image(systemName: "arrow.down.circle").foregroundStyle(Tokens.Colors.label2)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityHint(L10n.saveToDevice)
                        .accessibilityAddTraits(choice.id == preselected ? .isSelected : [])
                    }
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
        }
        .fittedSheet(rows: VideoQualityText.choices.count + Self.noteRows(dataSaver: dataSaver))
    }

    /// The rows' worth of height the lines under the rows add: with Data Saver on, the default's line.
    static func noteRows(dataSaver: Bool) -> Int { dataSaver ? 1 : 0 }
}

extension View {
    /// «Сохранить офлайн»'s quality sheet over a page: it opens when `model` has an ask for `page` (and `enabled`), and
    /// `save` gets the ask with the quality tapped (a movie, an episode, or a season: the ask says which) and, with
    /// «Озвучки» set to «Спрашивать каждый раз», the voice-overs ticked (`DownloadAskSheet`; nil: the rule's).
    func qualitySheet(model: AppModel, page: Int64, enabled: Bool = true,
                      save: @escaping (QualityAsk, String, [AudioPick]?) -> Void) -> some View {
        sheet(isPresented: Binding(get: { enabled && model.qualitySheet?.pageId == page },
                                   set: { if !$0 { model.qualitySheet = nil } })) {
            if let ask = model.qualitySheet {
                if model.downloadAudioMode == .ask {
                    DownloadAskSheet(title: ask.title, dataSaver: model.dataSaver, episodes: ask.seasonId == nil ? 1 : ask.episodes,
                                     load: { [weak model] quality in
                                         await model?.copyOptions(itemId: ask.trackSource ?? ask.itemId, quality: quality)
                                     },
                                     picks: { [weak model] in
                                         await model?.askAudioPicks(itemId: ask.trackSource ?? ask.itemId, seriesId: ask.seriesId)
                                     },
                                     onSave: { save(ask, $0, $1) }, onCancel: { model.qualitySheet = nil })
                } else {
                    VideoQualitySheet(title: ask.title, dataSaver: model.dataSaver, onSave: { save(ask, $0, nil) },
                                      onCancel: { model.qualitySheet = nil })
                }
            }
        }
    }
}
