import SwiftUI
import UIKit
import WidgetKit

struct RemainingEntry: TimelineEntry {
    var date: Date
    var count: Int
    var hasSnapshot: Bool
    var isAppGroupAvailable: Bool = true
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
                              hasSnapshot: snapshot != nil,
                              isAppGroupAvailable: WatchSharedStore.isAppGroupAvailable)
    }
}

struct RemainingComplicationView: View {
    @Environment(\.widgetFamily) private var family
    var entry: RemainingEntry

    var body: some View {
        if !entry.isAppGroupAvailable {
            Label("共有不可", systemImage: "exclamationmark.triangle")
                .surfaceTitleClipped()
        } else {
        switch family {
        case .accessoryInline:
            Label(entry.hasSnapshot ? "残り\(entry.count)件" : "毎日ちょっとずつ",
                  systemImage: "checkmark.circle")
                .surfaceTitleClipped()
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label("毎日ちょっとずつ", systemImage: "checkmark.circle")
                    .surfaceTitleClipped()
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
}

struct HelloWatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HelloWatchRemaining", provider: RemainingProvider()) { entry in
            RemainingComplicationView(entry: entry)
                .containerBackground(.clear, for: .widget)
                .widgetURL(URL(string: "mainichi-chotto://remaining"))
        }
        .configurationDisplayName("残り件数")
        .description("毎日ちょっとずつの残り件数を表示します。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct PomodoroEntry: TimelineEntry {
    var date: Date
    var pomodoro: WatchPomodoroSnapshot?
    var isAppGroupAvailable: Bool = true
}

struct PomodoroProvider: TimelineProvider {
    func placeholder(in context: Context) -> PomodoroEntry {
        PomodoroEntry(date: Date(), pomodoro: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (PomodoroEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PomodoroEntry>) -> Void) {
        let now = Date()
        let pomodoro = WatchSharedStore.loadSnapshot()?.pomodoro
        var entries = [PomodoroEntry(
            date: now, pomodoro: pomodoro,
            isAppGroupAvailable: WatchSharedStore.isAppGroupAvailable)]
        // An entry at each phase end, following auto-start
        // into the next phases with the settings the iPhone
        // sent, the same pre-built switching as the iPhone
        // widget. The countdown text itself ticks every
        // second without timeline reloads.
        if let pomodoro {
            var cursor = pomodoro.state.effective(
                at: now, settings: pomodoro.settings)
            var cursorDate = now
            for _ in 0..<8 {
                guard cursor.phase.isRunningPhase, !cursor.isPaused,
                      let endsAt = cursor.endsAt,
                      endsAt > cursorDate else { break }
                entries.append(PomodoroEntry(
                    date: endsAt, pomodoro: pomodoro,
                    isAppGroupAvailable: WatchSharedStore.isAppGroupAvailable))
                cursor = pomodoro.state.effective(
                    at: endsAt, settings: pomodoro.settings)
                cursorDate = endsAt
            }
            if entries.count > 1 {
                // Reload at the last pre-built phase end when
                // auto-start is still chaining, so further
                // phases are generated; otherwise refresh
                // periodically as before.
                let last = entries[entries.count - 1].date
                let next = cursor.phase.isRunningPhase
                    && !cursor.isPaused
                    ? last
                    : last.addingTimeInterval(15 * 60)
                completion(Timeline(entries: entries,
                                    policy: .after(next)))
                return
            }
        }
        completion(Timeline(
            entries: entries,
            policy: .after(now.addingTimeInterval(15 * 60))))
    }

    private func currentEntry() -> PomodoroEntry {
        PomodoroEntry(
            date: Date(),
            pomodoro: WatchSharedStore.loadSnapshot()?.pomodoro,
            isAppGroupAvailable: WatchSharedStore.isAppGroupAvailable)
    }
}

struct PomodoroComplicationView: View {
    @Environment(\.widgetFamily) private var family
    var entry: PomodoroEntry

    private var state: PomodoroState? {
        // The settings travel with the snapshot; without
        // them an auto-started phase would show as
        // 集中おわり / 休憩おわり here.
        entry.pomodoro.map {
            $0.state.effective(at: entry.date, settings: $0.settings)
        }
    }

    private var phaseLabel: String {
        guard let state else { return "ポモドーロ" }
        if state.phase == .idle { return "待機" }
        return state.isPaused ? "\(state.phase.label)・停止" : state.phase.label
    }

    @ViewBuilder
    private var timeText: some View {
        if let pomodoro = entry.pomodoro, let state {
            if state.phase.isRunningPhase, !state.isPaused, let endsAt = state.endsAt {
                Text(timerInterval: entry.date...max(entry.date, endsAt),
                     countsDown: true)
            } else if state.phase.isRunningPhase {
                Text(PomodoroStore.formatRemaining(state.remainingSeconds(at: entry.date)))
            } else if state.phase == .idle {
                Text(PomodoroStore.formatRemaining(pomodoro.settings.focusMinutes * 60))
            } else {
                Text("0:00")
            }
        } else {
            Text("25:00")
        }
    }

    var body: some View {
        if !entry.isAppGroupAvailable {
            Label("共有不可", systemImage: "exclamationmark.triangle")
                .surfaceTitleClipped()
        } else {
        switch family {
        case .accessoryInline:
            SurfaceTitlePriorityRow(spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                    Text(phaseLabel)
                        .surfaceTitleClipped()
                }
            } trailing: {
                timeText.monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                PomodoroTomatoLabel(text: phaseLabel, iconSize: 14)
                    .surfaceTitleClipped()
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                timeText
                    .font(.headline)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryCorner:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    TomatoIcon(size: 15)
                    timeText
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .widgetLabel(phaseLabel)
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    TomatoIcon(size: 15)
                    timeText
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        }
    }
}

struct HelloWatchPomodoroWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HelloWatchPomodoro", provider: PomodoroProvider()) { entry in
            PomodoroComplicationView(entry: entry)
                .containerBackground(.clear, for: .widget)
                .widgetURL(URL(string: "mainichi-chotto://pomodoro"))
        }
        .configurationDisplayName("ポモドーロ")
        .description("毎日ちょっとずつのポモドーロの残り時間を表示します。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct TaskProvider: TimelineProvider {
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
                              count: WatchSharedStore.taskRemainingCount(snapshot: snapshot),
                              hasSnapshot: snapshot != nil,
                              isAppGroupAvailable: WatchSharedStore.isAppGroupAvailable)
    }
}

struct TaskComplicationView: View {
    @Environment(\.widgetFamily) private var family
    var entry: RemainingEntry

    var body: some View {
        if !entry.isAppGroupAvailable {
            Label("共有不可", systemImage: "exclamationmark.triangle")
                .surfaceTitleClipped()
        } else {
        switch family {
        case .accessoryInline:
            Label(entry.hasSnapshot ? "タスク残り\(entry.count)件" : "タスク",
                  systemImage: "checklist")
                .surfaceTitleClipped()
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label("タスク", systemImage: "checklist")
                    .surfaceTitleClipped()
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
                    Image(systemName: "checklist")
                        .font(.caption)
                    Text(entry.hasSnapshot ? "\(entry.count)" : "-")
                        .font(.headline)
                }
            }
            .widgetLabel(entry.hasSnapshot ? "タスク残り\(entry.count)件" : "タスク")
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "checklist")
                        .font(.caption)
                    Text(entry.hasSnapshot ? "\(entry.count)" : "-")
                        .font(.headline)
                }
            }
        }
        }
    }
}

struct HelloWatchTaskWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HelloWatchTasks", provider: TaskProvider()) { entry in
            TaskComplicationView(entry: entry)
                .containerBackground(.clear, for: .widget)
                .widgetURL(URL(string: "mainichi-chotto://tasks"))
        }
        .configurationDisplayName("タスク")
        .description("毎日ちょっとずつのタスクだけの残り件数を表示します。タップするとタスクの一覧が開きます。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct HealthStepsEntry: TimelineEntry {
    var date: Date
    var health: HealthStepsDisplaySnapshot?
    var dayBoundaryMinutes: Int
    var hasSnapshot: Bool
    var isAppGroupAvailable: Bool = true

    var isCurrent: Bool {
        health?.isCurrent(at: date, dayBoundaryMinutes: dayBoundaryMinutes) ?? false
    }
}

struct HealthStepsProvider: TimelineProvider {
    func placeholder(in context: Context) -> HealthStepsEntry {
        HealthStepsEntry(date: Date(), health: nil, dayBoundaryMinutes: 0, hasSnapshot: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (HealthStepsEntry) -> Void) {
        completion(currentEntry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HealthStepsEntry>) -> Void) {
        let now = Date()
        let entry = currentEntry(at: now)
        // The iPhone app is the only HealthKit reader. It publishes a
        // fresh copy on launch / foreground / rollover; here we only
        // wake at the next logical-day boundary so stale steps are
        // not presented as today's.
        let next = HealthStepsDisplaySnapshot.nextBoundary(
            after: now, dayBoundaryMinutes: entry.dayBoundaryMinutes)
        completion(Timeline(entries: [entry, currentEntry(at: next)], policy: .after(next)))
    }

    private func currentEntry(at date: Date) -> HealthStepsEntry {
        let snapshot = WatchSharedStore.loadSnapshot()
        return HealthStepsEntry(date: date,
                                health: snapshot?.healthSteps,
                                dayBoundaryMinutes: snapshot?.dayBoundaryMinutes ?? 0,
                                hasSnapshot: snapshot != nil,
                                isAppGroupAvailable: WatchSharedStore.isAppGroupAvailable)
    }
}

struct HealthStepsComplicationView: View {
    @Environment(\.widgetFamily) private var family
    var entry: HealthStepsEntry

    private var title: String { entry.health?.periodTitle ?? "今日の歩数" }

    private var mainText: String {
        guard entry.isAppGroupAvailable else { return "共有不可" }
        guard entry.hasSnapshot else { return "iPhoneで開いてください" }
        guard let health = entry.health, health.enabled else { return "連携オフ" }
        guard entry.isCurrent else { return "アプリを開いて更新" }
        guard let steps = health.steps else { return "取得できません" }
        return "\(steps.formatted())歩"
    }

    private var detailText: String {
        guard entry.isAppGroupAvailable else {
            return "共有エリアが使えません"
        }
        guard let health = entry.health, health.enabled else {
            return "ヘルスケア連携はオフです"
        }
        guard entry.isCurrent else { return "朝に開くと前日分も確認" }
        guard let target = health.target else { return "目標を設定してください" }
        if health.achieved { return "目標\(target.formatted())歩・達成済み" }
        if let remaining = health.remainingSteps {
            return "目標\(target.formatted())歩・あと\(remaining.formatted())歩"
        }
        return "目標\(target.formatted())歩"
    }

    private var shortText: String {
        guard let health = entry.health, health.enabled, entry.isCurrent,
              let steps = health.steps else { return mainText }
        if steps >= 10_000 {
            return String(format: "%.1f万", Double(steps) / 10_000)
        }
        return steps.formatted()
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("\(title) \(mainText)", systemImage: "figure.walk")
                .surfaceTitleClipped()
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label(title, systemImage: "figure.walk")
                    .surfaceTitleClipped()
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(mainText)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(detailText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryCorner:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: entry.health?.achieved == true && entry.isCurrent
                          ? "checkmark.circle.fill" : "figure.walk")
                        .font(.caption)
                    Text(shortText)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
            }
            .widgetLabel("\(title) \(mainText)")
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: entry.health?.achieved == true && entry.isCurrent
                          ? "checkmark.circle.fill" : "figure.walk")
                        .font(.caption)
                    Text(shortText)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
            }
        }
    }
}

struct HelloWatchHealthStepsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HelloWatchHealthSteps", provider: HealthStepsProvider()) { entry in
            HealthStepsComplicationView(entry: entry)
                .containerBackground(.clear, for: .widget)
                .widgetURL(URL(string: "mainichi-chotto://steps"))
        }
        .configurationDisplayName("歩数")
        .description("今日（週ごとの場合は今週）の歩数と目標を表示します。iPhoneアプリを開いたときに更新されます。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct DailyNoteEntry: TimelineEntry {
    var date: Date
    var note: DailyNoteDisplaySnapshot?
    var dayBoundaryMinutes: Int
    var hasSnapshot: Bool
    var hideTitles: Bool = false
    var isAppGroupAvailable: Bool = true

    /// Today's note only; after rollover yesterday's copy is hidden.
    var currentNote: DailyNoteDisplaySnapshot? {
        guard let note, note.isCurrent(at: date, dayBoundaryMinutes: dayBoundaryMinutes)
        else { return nil }
        return note
    }
}

struct DailyNoteProvider: TimelineProvider {
    func placeholder(in context: Context) -> DailyNoteEntry {
        DailyNoteEntry(date: Date(), note: nil, dayBoundaryMinutes: 0, hasSnapshot: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (DailyNoteEntry) -> Void) {
        completion(currentEntry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DailyNoteEntry>) -> Void) {
        let now = Date()
        let entry = currentEntry(at: now)
        let next = HealthStepsDisplaySnapshot.nextBoundary(
            after: now, dayBoundaryMinutes: entry.dayBoundaryMinutes)
        completion(Timeline(entries: [entry, currentEntry(at: next)], policy: .after(next)))
    }

    private func currentEntry(at date: Date) -> DailyNoteEntry {
        let snapshot = WatchSharedStore.loadSnapshot()
        return DailyNoteEntry(date: date,
                              note: snapshot?.dailyNote,
                              dayBoundaryMinutes: snapshot?.dayBoundaryMinutes ?? 0,
                              hasSnapshot: snapshot != nil,
                              hideTitles: snapshot?.hideTitles ?? false,
                              isAppGroupAvailable: WatchSharedStore.isAppGroupAvailable)
    }
}

struct DailyNoteComplicationView: View {
    @Environment(\.widgetFamily) private var family
    var entry: DailyNoteEntry

    private var note: DailyNoteDisplaySnapshot? { entry.currentNote }
    private var mainText: String {
        if !entry.isAppGroupAvailable { return "共有不可" }
        if entry.hideTitles {
            return (note?.isEmpty ?? true) ? "まだありません" : "今日の一言があります"
        }
        guard entry.hasSnapshot else { return "iPhoneで開いてください" }
        guard let note, !note.isEmpty else { return "まだありません" }
        return note.memo.isEmpty ? "今日の写真" : note.memo
    }
    private var photoImage: UIImage? {
        guard entry.isAppGroupAvailable, !entry.hideTitles,
              let data = note?.photoData else { return nil }
        return UIImage(data: data)
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("今日の一言 \(mainText)", systemImage: "text.bubble")
                .surfaceTitleClipped()
        case .accessoryRectangular:
            HStack(spacing: 6) {
                if let photoImage {
                    Image(uiImage: photoImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 36, height: 36)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Label("今日の一言", systemImage: "text.bubble")
                        .surfaceTitleClipped()
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(mainText)
                        .font(.headline)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryCorner:
            ZStack {
                AccessoryWidgetBackground()
                if let photoImage {
                    Image(uiImage: photoImage)
                        .resizable()
                        .scaledToFill()
                        .clipShape(Circle())
                } else {
                    Image(systemName: "text.bubble")
                        .font(.title3)
                }
            }
            .widgetLabel("今日の一言 \(mainText)")
        default:
            ZStack {
                AccessoryWidgetBackground()
                if let photoImage {
                    Image(uiImage: photoImage)
                        .resizable()
                        .scaledToFill()
                        .clipShape(Circle())
                } else {
                    Image(systemName: "text.bubble")
                        .font(.title3)
                }
            }
        }
    }
}

struct HelloWatchDailyNoteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HelloWatchDailyNote", provider: DailyNoteProvider()) { entry in
            DailyNoteComplicationView(entry: entry)
                .containerBackground(.clear, for: .widget)
                .widgetURL(URL(string: "mainichi-chotto://daily-note"))
        }
        .configurationDisplayName("今日の一言")
        .description("今日の一言と写真を表示します。iPhoneで書いたものが同期されます。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

@main
struct HelloWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        HelloWatchWidget()
        HelloWatchTaskWidget()
        HelloWatchPomodoroWidget()
        HelloWatchHealthStepsWidget()
        HelloWatchDailyNoteWidget()
    }
}
