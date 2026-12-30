import SwiftUI
import VaultCore

/// The week «Календарь» shows. Another week's days never stand under its name:
/// a slow answer leaves the spinner, a failed one its error.
@MainActor @Observable
final class CalendarWeek {
    private(set) var days: [CalendarDay]?
    private(set) var error: String?
    /// The week (its Monday) `days` are of.
    @ObservationIgnored private var shown: String?

    /// `patience`: a quick answer takes the old week's place with no spinner between.
    func load(_ week: String, patience: Duration = .seconds(Tokens.Duration.standard),
              fetch: () async throws -> [CalendarDay], failed: (Error) -> String?) async {
        let another = week != shown
        if another { error = nil }
        let clear = Task {
            try? await Task.sleep(for: patience)
            if another, !Task.isCancelled { forget() }
        }
        defer { clear.cancel() }
        do {
            let answer = try await fetch()
            guard !Task.isCancelled else { return }
            days = answer
            shown = week
            error = nil
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, let message = failed(error) else { return }
            if another { forget() }
            self.error = message
        }
    }

    private func forget() {
        days = nil
        shown = nil
    }
}

/// «Календарь» (the web's calendar page, its week): what comes out of the
/// titles the profile follows, a week at a time, Monday to Sunday — a
/// section per day that has anything, a row per title (several episodes of
/// one title that day are one row, «С1, Э1–3»), the episode's still or the
/// poster, «Доступно» once it can be watched. ‹ › move a week, «Сегодня»
/// comes back. A row opens the title's page (closing «Настройки» first).
struct CalendarView: View {
    @Bindable var model: AppModel
    /// Any day of the week shown.
    @State private var anchor = Date()
    @State private var week = CalendarWeek()

    /// Monday to Sunday of the week of `date`.
    static func week(of date: Date, calendar: Calendar = .current) -> (from: Date, to: Date) {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day) // 1 = Sunday
        let monday = calendar.date(byAdding: .day, value: -((weekday + 5) % 7), to: day) ?? day
        return (monday, calendar.date(byAdding: .day, value: 6, to: monday) ?? monday)
    }

    /// One row of a day: a title, its episodes that day.
    struct Row: Identifiable, Equatable {
        var id: String
        var item: TrackingItem
        var label: String
        var available: Bool
    }

    /// A day's items, one row per title: «С1, Э1–3» for several of one season, else the first «+2».
    static func rows(_ items: [TrackingItem]) -> [Row] {
        var order: [String] = []
        var groups: [String: [TrackingItem]] = [:]
        for it in items {
            let key = "\(it.title.kind)-\(it.title.tmdbId)"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(it)
        }
        return order.compactMap { key in
            guard let g = groups[key], let first = g.first, let last = g.last else { return nil }
            let label: String
            if first.title.kind == "movie" {
                label = L10n.kindMovie
            } else if g.count == 1 {
                label = [L10n.episodeCode(season: first.season, episode: first.episode), first.name].filter { !$0.isEmpty }.joined(separator: " · ")
            } else if g.allSatisfy({ $0.season == first.season }) {
                label = L10n.episodeCode(season: first.season, episode: first.episode) + "–\(last.episode)"
            } else {
                label = L10n.episodeCode(season: first.season, episode: first.episode) + " +\(g.count - 1)"
            }
            return Row(id: key, item: first, label: label, available: g.contains(where: \.available))
        }
    }

    private var range: (from: Date, to: Date) { Self.week(of: anchor) }

    private var isThisWeek: Bool { Self.week(of: Date()).from == range.from }

    var body: some View {
        content
            .background(Tokens.Colors.bgRaised)
            .navigationTitle(L10n.calendar)
            .navigationSubtitle(Self.rangeTitle(range))
            .inlineTitle()
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { move(-1) } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel(L10n.calendarPreviousWeek)
                    if !isThisWeek {
                        Button(L10n.calendarToday) { anchor = Date() }
                    }
                    Button { move(1) } label: { Image(systemName: "chevron.forward") }
                        .accessibilityLabel(L10n.calendarNextWeek)
                }
            }
            .task(id: CalendarDay.ymd(range.from)) { await load() }
    }

    @ViewBuilder private var content: some View {
        if let error = week.error {
            EmptyStateView(title: L10n.calendarFailed, message: error, systemImage: "icloud.slash") { Task { await load() } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let days = week.days {
            let shown = days.filter { !$0.items.isEmpty }
            if shown.isEmpty {
                EmptyStateView(systemImage: "calendar", title: L10n.calendarEmpty, message: L10n.calendarEmptyHint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(shown, id: \.date) { day in
                        Section(Self.dayTitle(day)) {
                            ForEach(Self.rows(day.items)) { row in
                                Button { open(row.item) } label: { rowView(row) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
        } else {
            LoadingView()
        }
    }

    private func rowView(_ row: Row) -> some View {
        HStack(spacing: Tokens.Spacing.s3) {
            let still = row.item.still ?? ""
            RemoteImage(ref: still.isEmpty ? row.item.title.poster : still) { CardFallback(title: row.item.title.name, showTitle: false) }
                .frame(width: Tokens.Control.calendarThumb, height: Tokens.Control.calendarThumb * 9 / 16)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.thumb, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                Text(row.item.title.name)
                    .font(Tokens.Typography.rowTitle)
                    .foregroundStyle(Tokens.Colors.label)
                    .lineLimit(1)
                Text(row.label)
                    .font(Tokens.Typography.rowSubtitle)
                    .foregroundStyle(Tokens.Colors.label2)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if row.available { Badge(L10n.calendarAvailable) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// «Сегодня, 24 ноября» / «Среда, 26 ноября».
    static func dayTitle(_ day: CalendarDay) -> String {
        guard let date = day.day else { return day.date }
        let text = Formatters.date(template: "EEEEdMMMM").string(from: date)
        let capital = text.prefix(1).uppercased(with: L10n.locale) + text.dropFirst()
        return Calendar.current.isDateInToday(date) ? L10n.calendarToday + ", " + (DateFormatter.localizedDay(date)) : capital
    }

    /// «24–30 ноября».
    static func rangeTitle(_ r: (from: Date, to: Date)) -> String {
        let f = DateIntervalFormatter()
        f.locale = L10n.locale
        // the week over New Year names both years: short months, or it does not fit beside the arrows
        let calendar = Calendar.current
        f.dateTemplate = calendar.isDate(r.from, equalTo: r.to, toGranularity: .year) ? "dMMMM" : "dMMM"
        return f.string(from: r.from, to: r.to)
    }

    private func move(_ step: Int) {
        anchor = Calendar.current.date(byAdding: .day, value: 7 * step, to: range.from) ?? anchor
    }

    private func load() async {
        guard let api = model.api else { return }
        let r = range
        await week.load(CalendarDay.ymd(r.from)) {
            try await api.trackingCalendar(from: r.from, to: r.to)
        } failed: { error in
            model.consume(error) ? nil : AppModel.message(for: error, fallback: L10n.calendarFailed)
        }
    }

    /// The title's page, over «Настройки» closed.
    private func open(_ item: TrackingItem) {
        model.settingsOpen = false
        if let id = item.title.itemId {
            model.open(.item(id))
        } else if item.title.tmdbId > 0 {
            model.open(.title(kind: item.title.kind, tmdbId: item.title.tmdbId))
        }
    }
}

private extension DateFormatter {
    /// «24 ноября».
    static func localizedDay(_ date: Date) -> String {
        Formatters.date(template: "dMMMM").string(from: date)
    }
}

/// Whether the server has «Календарь» (an older one answers 404): asked each
/// time «Настройки» opens; the row shows only when it does. The last answer is
/// kept per server and profile, so the row is there from the start.
@MainActor
enum CalendarAvailability {
    private static func key(_ account: ServerAccount) -> String { "vault.calendar.\(account.storageKey)" }

    static func remembered(_ account: ServerAccount?, _ defaults: UserDefaults) -> Bool {
        account.map { defaults.bool(forKey: key($0)) } ?? false
    }

    static func check(_ api: APIClient?, for account: ServerAccount?, _ defaults: UserDefaults) async -> Bool {
        guard let api, let account else { return false }
        let today = Date()
        do {
            _ = try await api.trackingCalendar(from: today, to: today)
            defaults.set(true, forKey: key(account))
        } catch APIError.notFound {
            forget(account, defaults)
        } catch {
            // no answer says nothing about the calendar
        }
        return remembered(account, defaults)
    }

    /// The profile signed out of this device.
    static func forget(_ account: ServerAccount, _ defaults: UserDefaults) {
        defaults.removeObject(forKey: key(account))
    }
}
