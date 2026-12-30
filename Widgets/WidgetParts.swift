import SwiftUI
import VaultCore
import WidgetKit

/// A picture that fills its place; its name on a dark plate when there is none.
struct Picture: View {
    var data: Data?
    var title: String

    var body: some View {
        Look.fill
            .overlay {
                if let data, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        // tinted and clear home screens: a poster stays a poster
                        .widgetAccentedRenderingMode(.fullColor)
                        .scaledToFill()
                } else {
                    Text(title)
                        .font(Look.badge)
                        .foregroundStyle(Look.label2)
                        .multilineTextAlignment(.center)
                        .padding(Look.captionGap)
                }
            }
            .clipped()
    }
}

struct Bar: View {
    var fraction: Double

    var body: some View {
        Capsule().fill(Look.track)
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    Capsule().fill(Look.onMedia).frame(width: max(Look.bar, g.size.width * fraction)).widgetAccentable()
                }
            }
            .frame(height: Look.bar)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "\(Int(fraction * 100)) %"))
    }
}

/// How far a title is, or a programme on air (that one moves by itself).
struct Progress: View {
    var item: WidgetItemView

    var body: some View {
        if let start = item.item.start, let end = item.item.end, start < end {
            ProgressView(timerInterval: start...end, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                .progressViewStyle(.linear)
                .tint(Look.onMedia)
        } else if item.item.progress > 0 {
            Bar(fraction: item.item.progress)
        }
    }
}

struct Header: View {
    var title: String
    var body: some View {
        HStack {
            Text(title).font(Look.cardTitle).foregroundStyle(Look.label).widgetAccentable()
            Spacer(minLength: 0)
            Image(systemName: "play.house").font(Look.header).foregroundStyle(Look.label2).accessibilityHidden(true)
        }
        .lineLimit(1)
    }
}
