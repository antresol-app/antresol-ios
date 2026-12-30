import SwiftUI
import VaultCore
import WidgetKit

/// Posters side by side: «Продолжить», «Новинки».
struct ShelfWidgetView: View {
    var entry: Entry
    var title: String
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Frame(entry: entry, title: title) { items in
            switch family {
            case .systemSmall: Poster(item: items[0], line: line(items[0]), link: items[0].item.url)
            case .accessoryInline, .accessoryCircular, .accessoryRectangular: LockView(item: items[0], title: title, line: line(items[0]))
            case .systemMedium: grid(items, columns: 4, rows: 1)
            case .systemLarge: grid(items, columns: 3, rows: 2)
            default: grid(items, columns: 5, rows: items.count > 5 ? 2 : 1)
            }
        }
    }

    private func line(_ v: WidgetItemView) -> String { v.item.subtitle }

    private func grid(_ items: [WidgetItemView], columns: Int, rows: Int) -> some View {
        VStack(alignment: .leading, spacing: Look.gap) {
            Header(title: title)
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: Look.gap) {
                    ForEach(0..<columns, id: \.self) { c in
                        if r * columns + c < items.count { tile(items[r * columns + c], named: family != .systemMedium) } else { Color.clear }
                    }
                }
            }
        }
        .padding(Look.margin)
    }

    private func tile(_ v: WidgetItemView, named: Bool) -> some View {
        Link(destination: v.item.url) {
            VStack(alignment: .leading, spacing: Look.captionGap) {
                Picture(data: v.poster, title: v.item.title)
                    .overlay(alignment: .bottom) {
                        if v.item.progress > 0 { Bar(fraction: v.item.progress).padding(Look.inset).background(LinearGradient(colors: Look.scrim, startPoint: .top, endPoint: .bottom)) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Look.radius, style: .continuous))
                if named { Text(v.item.title).font(Look.small).foregroundStyle(Look.label2).lineLimit(1) }
            }
        }
        .accessibilityLabel(v.item.title)
    }
}

/// Lines with a day or a programme: «Скоро выйдет», «ТВ сейчас».
struct RowsWidgetView: View {
    var entry: Entry
    var title: String
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Frame(entry: entry, title: title) { items in
            switch family {
            case .systemSmall: Poster(item: items[0], line: line(items[0]), link: items[0].item.url)
            case .accessoryInline, .accessoryCircular, .accessoryRectangular: LockView(item: items[0], title: title, line: line(items[0]))
            case .systemExtraLarge:
                // one wide column while one holds them all
                VStack(alignment: .leading, spacing: Look.gap) {
                    Header(title: title)
                    HStack(alignment: .top, spacing: Look.margin * 2) {
                        list(Array(items.prefix(5)), of: 5, header: false)
                        if items.count > 5 { list(Array(items.dropFirst(5)), of: 5, header: false) }
                    }
                }
                .padding(Look.margin)
            default: list(items, of: family == .systemMedium ? 2 : 5, header: true).padding(Look.margin)
            }
        }
    }

    private func line(_ v: WidgetItemView) -> String {
        if let end = v.item.end { return "\(v.item.subtitle) · \(entry.text.until(end))" }
        guard let day = v.item.start else { return v.item.subtitle == v.item.title ? "" : v.item.subtitle }
        return [entry.text.day(day, from: entry.date), v.item.subtitle].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func list(_ items: [WidgetItemView], of slots: Int, header: Bool) -> some View {
        VStack(alignment: .leading, spacing: Look.gap) {
            if header { Header(title: title) }
            ForEach(0..<slots, id: \.self) { i in
                if i < items.count { row(items[i]) } else { Color.clear }
            }
        }
    }

    private func row(_ v: WidgetItemView) -> some View {
        Link(destination: v.item.url) {
            HStack(spacing: Look.gap) {
                Color.clear.aspectRatio(16 / 10, contentMode: .fit)
                    .overlay { Picture(data: v.wide, title: "") }
                    .clipShape(RoundedRectangle(cornerRadius: Look.radius, style: .continuous))
                VStack(alignment: .leading, spacing: Look.lineGap) {
                    Text(v.item.title).font(Look.cardTitle).foregroundStyle(Look.label).lineLimit(1)
                    if !line(v).isEmpty { Text(line(v)).font(Look.rowSubtitle).foregroundStyle(Look.label2).lineLimit(1) }
                    Progress(item: v)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
        }
    }
}

/// A small widget: one picture all over («Афиша»).
struct Poster: View {
    var item: WidgetItemView
    var line: String
    var link: URL

    var body: some View {
        Picture(data: item.wide, title: "")
            .overlay(alignment: .bottom) {
                VStack(alignment: .leading, spacing: Look.posterLineGap) {
                    Text(item.item.title).font(Look.cardTitle).foregroundStyle(Look.onMedia).lineLimit(2)
                    if !line.isEmpty { Text(line).font(Look.small).foregroundStyle(Look.onMedia2).lineLimit(1) }
                    Progress(item: item)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Look.margin)
                .padding(.top, Look.margin * 2)
                .background(LinearGradient(colors: Look.scrim, startPoint: .top, endPoint: .bottom))
            }
            .widgetURL(link)
    }
}

struct LockView: View {
    var item: WidgetItemView
    var title: String
    var line: String
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label(line.isEmpty ? item.item.title : "\(item.item.title) · \(line)", systemImage: "play.house")
            case .accessoryCircular:
                Gauge(value: item.item.progress) { Image(systemName: "play.fill") }.gaugeStyle(.accessoryCircularCapacity)
            default:
                VStack(alignment: .leading, spacing: Look.lockLineGap) {
                    Text(title).font(Look.tiny).widgetAccentable()
                    Text(item.item.title).font(Look.lockTitle).lineLimit(1)
                    if !line.isEmpty { Text(line).font(Look.small).lineLimit(1) }
                    if item.item.progress > 0 { Gauge(value: item.item.progress) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // hidden on a locked screen when the phone's owner hides such things
        .privacySensitive()
        .accessibilityLabel("\(item.item.title) \(line)")
        .widgetURL(item.item.url)
    }
}

/// The dark plate, and what stands in for titles when there are none.
struct Frame<Content: View>: View {
    var entry: Entry
    var title: String
    @ViewBuilder var content: ([WidgetItemView]) -> Content
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch entry.state {
            case .items(let items): content(items)
            case .empty: note(entry.text.nothing)
            case .signedOut: note(entry.text.signedOut)
            case .unreachable: note(entry.text.unreachable)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .containerBackground(for: .widget) { if family.isAccessory { Color.clear } else { Look.background } }
    }

    @ViewBuilder private func note(_ text: String) -> some View {
        if family == .accessoryCircular {
            Image(systemName: "play.house").font(Look.symbol)
        } else if family.isAccessory {
            Text(text).font(Look.small)
        } else {
            VStack(alignment: .leading, spacing: Look.inset) {
                Header(title: title)
                Spacer(minLength: 0)
                Text(text).font(Look.rowSubtitle).foregroundStyle(Look.label2)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Look.margin)
        }
    }
}
