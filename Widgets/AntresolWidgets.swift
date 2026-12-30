import SwiftUI
import VaultCore
import WidgetKit

@main
struct AntresolWidgets: WidgetBundle {
    var body: some Widget {
        ContinueWidget()
        UpcomingWidget()
        RecentWidget()
        TVWidget()
    }
}

/// The gallery before the first answer: plain plates in the right places.
func placeholderEntry(_ count: Int) -> Entry {
    let text = WidgetText(nil)
    let items = (0..<count).map { i in
        WidgetItemView(item: WidgetItem(id: "\(i)", title: "Antresol", subtitle: "", url: URL(string: "antresol://open")!, progress: 0.4))
    }
    return Entry(date: .now, state: .items(items), text: text)
}

/// The next asking: sooner when the server did not answer.
func next(_ entry: Entry, _ minutes: Double) -> Date {
    if case .unreachable = entry.state { return entry.date + 15 * 60 }
    return entry.date + minutes * 60
}

struct ContinueProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { placeholderEntry(Plan.shelf(context.family).count) }
    func snapshot(for intent: ContinueIntent, in context: Context) async -> Entry { await load(intent, context.family) }
    func timeline(for intent: ContinueIntent, in context: Context) async -> Timeline<Entry> {
        let e = await load(intent, context.family)
        return Timeline(entries: [e], policy: .after(next(e, 30)))
    }
    private func load(_ intent: ContinueIntent, _ family: WidgetFamily) async -> Entry {
        let show = intent.show.core
        return await makeEntry("continue \(show.rawValue)", plan: .shelf(family), family: family) { api, s in
            WidgetContent.continuing(try await api.home(), show, user: s.account.storageKey)
        }
    }
}

struct ContinueWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "continue", intent: ContinueIntent.self, provider: ContinueProvider()) {
            ShelfWidgetView(entry: $0, title: $0.text.continuing)
        }
        .configurationDisplayName("Continue")
        .description("Pick up what you were watching, reading or listening to.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct UpcomingProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { placeholderEntry(Plan.rows(context.family).count) }
    func snapshot(for intent: UpcomingIntent, in context: Context) async -> Entry { await load(intent, context.family) }
    func timeline(for intent: UpcomingIntent, in context: Context) async -> Timeline<Entry> {
        let e = await load(intent, context.family)
        // «Завтра» turns into «Сегодня» at midnight
        let midnight = Calendar.current.startOfDay(for: e.date + 86_400)
        return Timeline(entries: [e], policy: .after(min(next(e, 120), midnight + 60)))
    }
    private func load(_ intent: UpcomingIntent, _ family: WidgetFamily) async -> Entry {
        let show = intent.show.core, days = intent.span.days
        return await makeEntry("upcoming \(show.rawValue) \(days)", plan: .rows(family), family: family) { api, s in
            let now = Date(), text = WidgetText(s.language)
            let list = try await api.trackingCalendar(from: now, to: now + Double(days) * 86_400)
            return WidgetContent.upcoming(list, show, user: s.account.storageKey, now: now, episodes: text.episodes)
        }
    }
}

struct UpcomingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "upcoming", intent: UpcomingIntent.self, provider: UpcomingProvider()) {
            RowsWidgetView(entry: $0, title: $0.text.upcoming)
        }
        .configurationDisplayName("Coming Soon")
        .description("New episodes and movies you follow, by day.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct RecentProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { placeholderEntry(Plan.shelf(context.family).count) }
    func snapshot(for intent: RecentIntent, in context: Context) async -> Entry { await load(intent, context.family) }
    func timeline(for intent: RecentIntent, in context: Context) async -> Timeline<Entry> {
        let e = await load(intent, context.family)
        return Timeline(entries: [e], policy: .after(next(e, 120)))
    }
    private func load(_ intent: RecentIntent, _ family: WidgetFamily) async -> Entry {
        let show = intent.show.core
        return await makeEntry("recent \(show.rawValue)", plan: .shelf(family), family: family) { api, s in
            WidgetContent.recent(try await api.home(), show, user: s.account.storageKey)
        }
    }
}

struct RecentWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "recent", intent: RecentIntent.self, provider: RecentProvider()) {
            ShelfWidgetView(entry: $0, title: $0.text.recent)
        }
        .configurationDisplayName("New")
        .description("The latest movies and episodes in your library.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

struct TVProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { placeholderEntry(Plan.rows(context.family).count) }
    func snapshot(for intent: TVIntent, in context: Context) async -> Entry { await load(intent, context.family) }
    func timeline(for intent: TVIntent, in context: Context) async -> Timeline<Entry> {
        let e = await load(intent, context.family)
        var at = next(e, 60)
        if case .items(let views) = e.state, let change = WidgetContent.changes(views.map(\.item), after: e.date).first {
            // a programme ended: ask again, but never more often than every 10 minutes
            at = max(e.date + 600, min(at, change + 5))
        }
        return Timeline(entries: [e], policy: .after(at))
    }
    private func load(_ intent: TVIntent, _ family: WidgetFamily) async -> Entry {
        let picked = (intent.channels ?? []).map { Int64($0.id) }
        return await makeEntry("tv \(picked)", plan: .rows(family), family: family) { api, s in
            WidgetContent.onAir(try await api.channels(), picked: picked, user: s.account.storageKey, at: Date())
        }
    }
}

struct TVWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "tv", intent: TVIntent.self, provider: TVProvider()) {
            RowsWidgetView(entry: $0, title: $0.text.tv)
        }
        .configurationDisplayName("On TV Now")
        .description("What is on your channels right now.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}
