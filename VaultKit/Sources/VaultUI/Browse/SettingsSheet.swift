import SwiftUI
import VaultCore

/// «Настройки» (the profile menu): every setting of the app on one screen,
/// as iOS Settings groups them — «Видео» («Экономия трафика», this device's), «Загрузки» («Озвучки»), «Кэш»,
/// «Звук и субтитры» and «ТВ» (the former «Просмотр»), «Язык интерфейса», «Адрес вне дома» (a page of its own) and
/// «О приложении» last.
struct SettingsSheet: View {
    @Bindable var model: AppModel
    /// nil for a kid (the parents set its sound).
    @State var playback: PlaybackPrefsModel?
    @State var channels: ChannelPrefsModel
    var onClose: () -> Void
    /// The server has «Календарь» (asked when the sheet opens; nil until then: the last answer).
    @State private var hasCalendar: Bool?
    /// «Кэш»'s size (nil while it is counted).
    @State private var cacheBytes: Int64?

    var body: some View {
        SheetChrome(title: L10n.settings, onCancel: onClose) {
            Form {
                if hasCalendar ?? CalendarAvailability.remembered(model.account, model.defaults) {
                    // the web's «Календарь» (its profile menu): what comes out of the followed titles
                    Section {
                        NavigationLink {
                            CalendarView(model: model)
                        } label: {
                            Label(L10n.calendar, systemImage: "calendar").foregroundStyle(Tokens.Colors.label)
                        }
                        .accessibilityIdentifier("settings-calendar")
                    }
                }
                // this device's: the switch is not the profile's (a kid's too)
                Section {
                    Toggle(L10n.dataSaver, isOn: $model.dataSaver)
                        .accessibilityIdentifier("settings-data-saver")
                } header: {
                    Text(L10n.videoHeading)
                }
                // this device's: which voice-overs a downloaded video carries
                Section {
                    NavigationLink {
                        DownloadAudioModePage(mode: $model.downloadAudioMode)
                    } label: {
                        LabeledContent {
                            Text(DownloadAudioText.mode(model.downloadAudioMode)).lineLimit(1)
                        } label: {
                            Text(L10n.audioTracks).foregroundStyle(Tokens.Colors.label)
                        }
                    }
                    .accessibilityIdentifier("settings-download-audio")
                } header: {
                    Text(L10n.downloadsTitle)
                }
                CacheSection(bytes: cacheBytes) {
                    Task {
                        await model.clearCache()
                        cacheBytes = await model.cacheBytes()
                    }
                }
                PlaybackPrefsSections(model: playback, channels: channels)
                UILanguageSection(model: model)
                Section {
                    NavigationLink {
                        AddressPage(model: model)
                    } label: {
                        LabeledContent {
                            Text(verbatim: AddressPage.awayValue(model.account?.addresses ?? []))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } label: {
                            Text(L10n.addressAwayTitle).foregroundStyle(Tokens.Colors.label)
                        }
                    }
                    .accessibilityIdentifier("settings-address")
                }
                Section {
                    NavigationLink {
                        ScrollView { about.content }
                            .navigationTitle(L10n.about)
                            .navigationSubtitle(AppLinks.version().map(L10n.version) ?? "")
                            .inlineTitle()
                    } label: {
                        Text(L10n.about).foregroundStyle(Tokens.Colors.label)
                    }
                    .accessibilityIdentifier("settings-about")
                }
            }
        }
        .announces(playback?.error ?? channels.error)
        .task { hasCalendar = await CalendarAvailability.check(model.api, for: model.account, model.defaults) }
        .task { cacheBytes = await model.cacheBytes() }
        .task {
            await channels.load()
            await playback?.load()
        }
        .frame(minWidth: Tokens.Control.sheetMinWidth, minHeight: Tokens.Control.sheetMinHeight)
    }

    private var about: AboutSheet {
        AboutSheet(privacyPolicy: model.privacyPolicyURL, install: model.installURL, version: AppLinks.version(),
                   open: { model.openLink($0) }, onClose: {})
    }
}
