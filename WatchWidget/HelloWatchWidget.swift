import SwiftUI
import WidgetKit

struct RemainingEntry: TimelineEntry {
    var date: Date
    var count: Int
    var hasSnapshot: Bool
}

struct RemainingProvider: TimelineProvider {
    func placeholder(in context: Context) -> RemainingEntry {
        RemainingEntry(date: Date(), count: 0, hasSnapshot: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (RemainingEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RemainingEntry>) -> Void) {
        let entry = currentEntry()
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: entry.date)
            ?? entry.date.addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func currentEntry() -> RemainingEntry {
        let snapshot = WatchSharedStore.loadSnapshot()
        return RemainingEntry(date: Date(),
                              count: WatchSharedStore.remainingCount(snapshot: snapshot),
                              hasSnapshot: snapshot != nil)
    }
}

struct RemainingComplicationView: View {
    @Environment(\.widgetFamily) private var family
    var entry: RemainingEntry

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(entry.hasSnapshot ? "残り\(entry.count)件" : "毎日ちょっとずつ",
                  systemImage: "checkmark.circle")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label("毎日ちょっとずつ", systemImage: "checkmark.circle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(entry.hasSnapshot ? "残り\(entry.count)件" : "iPhoneで開いてください")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryCorner:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "checkmark.circle")
                        .font(.caption)
                    Text(entry.hasSnapshot ? "\(entry.count)" : "-")
                        .font(.headline)
                }
            }
            .widgetLabel(entry.hasSnapshot ? "残り\(entry.count)件" : "毎日ちょっとずつ")
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "checkmark.circle")
                        .font(.caption)
                    Text(entry.hasSnapshot ? "\(entry.count)" : "-")
                        .font(.headline)
                }
            }
        }
    }
}

struct HelloWatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HelloWatchRemaining", provider: RemainingProvider()) { entry in
            RemainingComplicationView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("残り件数")
        .description("毎日ちょっとずつの残り件数を表示します。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

@main
struct HelloWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        HelloWatchWidget()
    }
}
