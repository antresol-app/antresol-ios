import SwiftUI
import VaultCore

// «Попросить»: what a kid profile has where an adult has «Смотреть» — a
// search result's button, the title page's, and the state of what was asked.

/// Where a request stands, as a line: an icon and the words (a refusal's
/// reason under it).
struct RequestStatusLine: View {
    var request: KidRequest
    /// The title page's size.
    var large = false

    static func text(_ status: KidRequest.Status) -> String {
        switch status {
        case .pending: L10n.requestPending
        case .approved: L10n.requestApproved
        case .declined: L10n.requestDeclined
        case .inLibrary: L10n.requestInLibrary
        }
    }

    static func symbol(_ status: KidRequest.Status) -> String {
        switch status {
        case .pending: "clock"
        case .approved, .inLibrary: "checkmark.circle"
        case .declined: "info.circle"
        }
    }

    private var tint: Color {
        switch request.status {
        case .pending: Tokens.Colors.label2
        case .approved, .inLibrary: Tokens.Colors.green
        case .declined: Tokens.Colors.orange
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
            Label(Self.text(request.status), systemImage: Self.symbol(request.status))
                .font(large ? Tokens.Typography.buttonSmall : Tokens.Typography.captionStrong)
                .foregroundStyle(tint)
            if request.status == .declined, let reason = request.reason {
                Text(L10n.requestReason(reason))
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Colors.label2)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The control of one title: «Попросить», or where its request stands, or
/// why it cannot be asked for. Nothing for a title the server sent no state for.
struct RequestControl: View {
    var model: AppModel
    var kind: String
    var state: RequestState?
    var ask: KidRequestAsk
    /// The title page's own: a prominent button as wide as the page.
    var large = false

    var body: some View {
        if let state {
            let slot = RequestState.slot(kind: kind, key: state.key)
            if let request = model.requests.request(kind: kind, state: state) {
                if large { LargeStatus(model: model, request: request) } else { RequestStatusLine(request: request) }
            } else if let why = model.requests.blocked[slot] ?? (state.allowed ? nil : state.blocked) {
                Text(why)
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Colors.label2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
                    ActionButton(large ? L10n.requestAskParent : L10n.requestAsk, systemImage: "paperplane",
                                 role: large ? .primary : .secondary, size: large ? .regular : .compact, fill: large,
                                 busy: model.requests.asking.contains(slot)) {
                        Task { _ = await model.requests.ask(ask, slot: slot, api: model.api) }
                    }
                    .accessibilityLabel(large ? L10n.requestAskParent : L10n.requestAskFor(ask.title))
                    if model.requests.failed.contains(slot) {
                        Text(L10n.requestAskFailed)
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Colors.label2)
                    }
                }
            }
        }
    }
}

/// The state under a title page's header: the line in a quiet capsule, or
/// the library's page when the title has come.
private struct LargeStatus: View {
    var model: AppModel
    var request: KidRequest

    var body: some View {
        if request.status == .inLibrary, let id = request.libraryItemId {
            ActionButton(L10n.requestInLibrary, systemImage: "checkmark.circle", role: .secondary) { model.open(.item(id)) }
        } else {
            RequestStatusLine(request: request, large: true)
                .padding(.horizontal, Tokens.Spacing.s4)
                .padding(.vertical, Tokens.Spacing.s3)
                .background(Tokens.Colors.fill3, in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
        }
    }
}

/// «Попросить» in the search: what the library lacks, one row per title.
struct RequestSearchSection: View {
    var model: AppModel
    var answer: SearchModel.AskSection

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
            SectionHeader(L10n.requestSection)
            if answer.items.isEmpty {
                if answer.loading {
                    LoadingView(inline: true).frame(maxWidth: .infinity)
                } else if answer.failed {
                    Label(L10n.requestSearchFailed, systemImage: "icloud.slash")
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.label2)
                }
            }
            ForEach(answer.items) { c in
                RequestRow(kind: c.kind, title: c.title, byline: c.kind == "comic" ? nil : c.subtitle, year: c.year, poster: c.poster,
                           open: c.isVideo ? { model.open(.title(kind: c.kind, tmdbId: c.tmdbId)) } : nil) {
                    RequestControl(model: model, kind: c.kind, state: c.kidRequest, ask: c.ask)
                }
                RowSeparator()
            }
        }
        .padding(.horizontal, Tokens.Spacing.gutter)
    }
}

/// «Мои запросы»: what the profile asked for and what the parents answered.
struct MyRequestsView: View {
    @Bindable var model: AppModel

    var body: some View {
        let list = model.requests.list
        Group {
            if list.isEmpty, model.requests.loaded {
                EmptyStateView(systemImage: "paperplane", title: L10n.requestsEmpty, message: L10n.requestsEmptyHint)
            } else if list.isEmpty {
                LoadingView()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
                        ForEach(list) { r in
                            RequestRow(kind: r.kind, title: r.hidden ? L10n.requestHidden : r.title, byline: r.hidden || r.kind == "comic" ? nil : r.subtitle,
                                       year: r.hidden ? nil : r.year, poster: r.poster, locked: r.hidden, open: opener(r)) {
                                RequestStatusLine(request: r)
                            }
                            RowSeparator()
                        }
                    }
                    .padding(.horizontal, Tokens.Spacing.gutter)
                    .padding(.vertical, Tokens.Spacing.s2)
                }
                .refreshable { await model.requests.refresh(api: model.api) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.Colors.bg)
        .navigationTitle(L10n.myRequests)
        .task { await model.requests.load(api: model.api) }
    }

    /// What a tap on a request opens: the library's page once the title is there, else a video's own page.
    private func opener(_ r: KidRequest) -> (() -> Void)? {
        guard !r.hidden else { return nil }
        if r.status == .inLibrary, let id = r.libraryItemId {
            let card = Card(id: id, kind: r.kind == "music" ? "album" : r.kind, title: r.title)
            return { model.open(Route.of(card)) }
        }
        guard r.isVideo, r.tmdbId > 0 else { return nil }
        return { model.open(.title(kind: r.kind, tmdbId: r.tmdbId)) }
    }
}
