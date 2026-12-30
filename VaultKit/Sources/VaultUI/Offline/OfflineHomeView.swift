import SwiftUI
import VaultCore

/// The whole app while the server cannot be reached (`.offline`) or refuses
/// this profile here (`.blocked`), the way Apple's apps say it:
/// - nothing saved on this device: one centred empty state (the system's
///   ContentUnavailableView): «Нет связи с сервером», one line on what to check,
///   «Повторить» and a plain «Изменить адрес сервера»;
/// - something saved: straight to «Загрузки», with one thin row on top
///   «Нет связи с сервером · Повторить». Videos and music play, audiobooks play,
///   books and manga open in the reader, all from the files on this device and
///   their saved pages, with no request to the server.
struct OfflineHomeView: View {
    @Bindable var model: AppModel
    /// The blocked message; nil when the server is just unreachable.
    var blocked: String?

    private var center: DownloadCenter { model.downloadCenter }
    @State private var shuffling = false

    var body: some View {
        Group {
            if center.saved.isEmpty {
                OfflineEmptyState(blocked: blocked, busy: model.busy) {
                    Task { await model.retry() }
                } changeAddress: {
                    model.changeServerAddress()
                }
            } else {
                list
            }
        }
        .background(Tokens.Colors.bg)
        .task { await center.refresh() }
        // a failed open from «На этом устройстве» does not linger here
        .onAppear { model.savedError = nil }
        .modifier(OfflinePlayback(model: model))
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s6) {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                    Text(L10n.downloadsTitle)
                        .font(Tokens.Typography.screenTitle)
                        .foregroundStyle(Tokens.Colors.label)
                        .accessibilityAddTraits(.isHeader)
                    OfflineStatusRow(message: blocked ?? L10n.offlineTitle, systemImage: blocked == nil ? "wifi.slash" : "lock",
                                     busy: model.busy) {
                        Task { await model.retry() }
                    }
                }
                if let error = model.savedError {
                    Text(error)
                        .font(Tokens.Typography.body)
                        .foregroundStyle(Tokens.Colors.red)
                }
                ForEach(center.savedSections) { section in
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                        DownloadSection(section: section, media: center.media) { entry in
                            Task { await model.openSaved(entry) }
                        } perform: { entry, action in
                            model.run(action, on: entry)
                        }
                        if section.kind == .album {
                            // the saved songs, shuffled (AppModel.shuffle falls back to them offline)
                            ShuffleAllButton(busy: shuffling) {
                                shuffling = true
                                Task {
                                    await model.shuffle(.all)
                                    shuffling = false
                                }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    if center.usedBytes > 0 {
                        Text(L10n.savedSize + " · " + L10n.fileSize(center.usedBytes))
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Colors.label2)
                    }
                    ChangeServerAddressButton(model: model, quiet: true)
                }
            }
            .frame(maxWidth: Tokens.Control.listWidth, alignment: .leading)
            .padding(.horizontal, Tokens.Spacing.gutter)
            .padding(.vertical, Tokens.Spacing.s4)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }
}

/// Nothing saved and no server: the system's empty state, centred, with
/// «Повторить» and a plain «Изменить адрес сервера» under it. A leaf composite.
struct OfflineEmptyState: View {
    /// The blocked message; nil when the server is just unreachable.
    var blocked: String?
    var busy = false
    var retry: () -> Void = {}
    var changeAddress: () -> Void = {}

    var body: some View {
        ContentUnavailableView {
            Label(blocked ?? L10n.offlineTitle, systemImage: blocked == nil ? "wifi.slash" : "lock")
        } description: {
            if blocked == nil { Text(L10n.offlineHint) }
        } actions: {
            ActionButton(L10n.retry, size: .compact, busy: busy, action: retry)
            TextLink(L10n.changeServerAddress, action: changeAddress)
                .disabled(busy)
        }
        .frame(maxWidth: Tokens.Control.emptyStateWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The players and the reader over the offline home (MainView has its own).
struct OfflinePlayback: ViewModifier {
    @Bindable var model: AppModel

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar(model: model) }
            #if os(iOS)
            // clear behind, as in MainView: no black strip over the card
            .fullScreenCover(isPresented: $model.nowPlayingOpen) { NowPlayingView(model: model).presentationBackground(.clear) }
            .fullScreenCover(isPresented: videoShown) { player.presentationBackground(.clear) }
            .fullScreenCover(isPresented: readerShown) { readerScreen }
            #else
            .overlay {
                if model.nowPlayingOpen {
                    NowPlayingView(model: model)
                        .ignoresSafeArea()
                        .onExitCommand { model.nowPlayingOpen = false }
                }
            }
            .overlay {
                if model.reader != nil {
                    readerScreen
                        .ignoresSafeArea()
                        .onExitCommand { model.reader?.close() }
                }
            }
            .overlay {
                if model.video != nil { player.ignoresSafeArea() }
            }
            #endif
    }

    @ViewBuilder private var player: some View {
        if let video = model.video {
            VideoPlayerView(controller: video, model: model)
                .tint(Tokens.Colors.accent)
        }
    }

    @ViewBuilder private var readerScreen: some View {
        if let reader = model.reader {
            ReaderScreen(reader: reader)
                .id(ObjectIdentifier(reader))
                .onAppear { model.readerAppeared() }
                .onDisappear { model.readerDisappeared(reader) }
                .tint(Tokens.Colors.accent)
        }
    }

    #if os(iOS)
    private var videoShown: Binding<Bool> {
        Binding(get: { model.video != nil }, set: { if !$0 { model.video?.close() } })
    }

    private var readerShown: Binding<Bool> {
        Binding(get: { model.reader != nil }, set: { if !$0 { model.reader?.close() } })
    }
    #endif
}
