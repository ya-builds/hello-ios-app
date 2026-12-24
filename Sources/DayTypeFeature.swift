import SwiftUI

/// Registered 通常の日 / 休みの日 periods, shown near the record
/// calendar for now. Only registered periods are listed; unregistered
/// days follow the calendar (Saturdays, Sundays and Japanese national
/// holidays are 休みの日, other weekdays are 通常の日).
struct DayPeriodSection: View {
    @Binding var periods: [DayPeriodOverride]
    var themeColor: Color = .teal
    var onChange: () -> Void = {}

    @State private var editorTarget: DayPeriodEditorTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("通常の日／休みの日", systemImage: "calendar.badge.clock")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    editorTarget = DayPeriodEditorTarget(period: nil)
                } label: {
                    Label("期間を追加", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
            }
            Text("登録していない日は、土日と祝日が休みの日、それ以外の平日が通常の日です。年末年始など自分の予定に合わせて期間を登録できます。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if periods.isEmpty {
                Text("登録した期間はありません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(periods) { period in
                    HStack(spacing: 8) {
                        Image(systemName: period.kind == .rest ? "moon.fill" : "sun.max.fill")
                            .foregroundStyle(period.kind == .rest ? Color.indigo : Color.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(dayPeriodRangeText(period))
                                .font(.subheadline)
                            Text(period.kind.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        editorTarget = DayPeriodEditorTarget(period: period)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(dayPeriodRangeText(period))、\(period.kind.label)。タップで編集")
                    .accessibilityAddTraits(.isButton)
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $editorTarget) { target in
            DayPeriodEditorView(
                period: target.period,
                existingPeriods: periods,
                themeColor: themeColor,
                onSave: { saved in
                    if let index = periods.firstIndex(where: { $0.id == saved.id }) {
                        periods[index] = saved
                    } else {
                        periods.append(saved)
                    }
                    periods.sort { $0.startDayKey < $1.startDayKey }
                    onChange()
                },
                onDelete: { id in
                    periods.removeAll { $0.id == id }
                    onChange()
                }
            )
        }
    }
}

struct DayPeriodEditorTarget: Identifiable {
    let id = UUID()
    var period: DayPeriodOverride?
}

func dayPeriodRangeText(_ period: DayPeriodOverride) -> String {
    func text(_ key: String) -> String {
        guard let date = DayTypeCalendar.date(forDayKey: key) else { return key }
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let weekday = ["日", "月", "火", "水", "木", "金", "土"][calendar.component(.weekday, from: date) - 1]
        if year == calendar.component(.year, from: Date()) {
            return "\(month)/\(day)（\(weekday)）"
        }
        return "\(year)/\(month)/\(day)（\(weekday)）"
    }
    if period.startDayKey == period.endDayKey {
        return text(period.startDayKey)
    }
    return "\(text(period.startDayKey))〜\(text(period.endDayKey))"
}

/// Picks a span on a month calendar (tap the first day, then the last
/// day) and whether the span is 通常の日 or 休みの日.
struct DayPeriodEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let period: DayPeriodOverride?
    let existingPeriods: [DayPeriodOverride]
    var themeColor: Color = .teal
    var onSave: (DayPeriodOverride) -> Void
    var onDelete: (UUID) -> Void

    @State private var kind: DayKind
    @State private var startDay: Date
    @State private var endDay: Date
    /// True after the first tap of a new span, waiting for the last day.
    @State private var pickingEnd = false
    @State private var displayedMonth: Date
    @State private var showingDeleteConfirm = false

    init(period: DayPeriodOverride?,
         existingPeriods: [DayPeriodOverride],
         themeColor: Color = .teal,
         onSave: @escaping (DayPeriodOverride) -> Void,
         onDelete: @escaping (UUID) -> Void) {
        self.period = period
        self.existingPeriods = existingPeriods
        self.themeColor = themeColor
        self.onSave = onSave
        self.onDelete = onDelete
        let calendar = Calendar.current
        let today = DayBoundary.logicalDate(for: Date())
        let start = period?.startDay ?? today
        let end = period?.endDay ?? today
        _kind = State(initialValue: period?.kind ?? .rest)
        _startDay = State(initialValue: start)
        _endDay = State(initialValue: end)
        _displayedMonth = State(initialValue: calendar.date(
            from: calendar.dateComponents([.year, .month], from: start)) ?? start)
    }

    private var calendar: Calendar { Calendar.current }

    private var draft: DayPeriodOverride {
        DayPeriodOverride(id: period?.id ?? UUID(),
                          startDay: startDay, endDay: endDay, kind: kind)
    }

    private var overlapsExisting: Bool {
        existingPeriods.contains { $0.id != period?.id && $0.overlaps(draft) }
    }

    private var daysInMonth: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: displayedMonth),
              let first = calendar.date(from: calendar.dateComponents([.year, .month], from: displayedMonth)) else {
            return []
        }
        var days: [Date?] = Array(repeating: nil, count: calendar.component(.weekday, from: first) - 1)
        for day in range {
            days.append(calendar.date(byAdding: .day, value: day - 1, to: first))
        }
        while days.count % 7 != 0 { days.append(nil) }
        return days
    }

    private func registeredKind(on day: Date) -> DayKind? {
        let key = DayTypeCalendar.dayKey(for: day)
        return existingPeriods.last {
            $0.id != period?.id && $0.contains(dayKey: key)
        }?.kind
    }

    private func tap(_ day: Date) {
        let day = calendar.startOfDay(for: day)
        if pickingEnd {
            if day < startDay {
                endDay = startDay
                startDay = day
            } else {
                endDay = day
            }
            pickingEnd = false
        } else {
            startDay = day
            endDay = day
            pickingEnd = true
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("種類", selection: $kind) {
                        ForEach(DayKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Button {
                            if let prev = calendar.date(byAdding: .month, value: -1, to: displayedMonth) {
                                displayedMonth = prev
                            }
                        } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("前の月")
                        Spacer()
                        Text("\(calendar.component(.year, from: displayedMonth))年\(calendar.component(.month, from: displayedMonth))月")
                            .font(.headline)
                        Spacer()
                        Button {
                            if let next = calendar.date(byAdding: .month, value: 1, to: displayedMonth) {
                                displayedMonth = next
                            }
                        } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("次の月")
                    }

                    HStack(spacing: 6) {
                        ForEach(Array(["日", "月", "火", "水", "木", "金", "土"].enumerated()), id: \.offset) { index, label in
                            Text(label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(index == 0 ? Color.red.opacity(0.8)
                                                 : (index == 6 ? Color.blue.opacity(0.8) : Color.secondary))
                                .frame(maxWidth: .infinity)
                        }
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 6) {
                        ForEach(Array(daysInMonth.enumerated()), id: \.offset) { _, day in
                            if let day {
                                dayCell(day)
                            } else {
                                Color.clear.frame(height: 44)
                            }
                        }
                    }

                    Text(pickingEnd
                         ? "終わりの日をタップしてください（同じ日でも大丈夫です）。"
                         : "\(dayPeriodRangeText(draft))を\(kind.label)にします。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if overlapsExisting {
                        Text("登録済みの期間と重なっています。重ならない期間を選んでください。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Text("色の付いた日は登録済みの期間です（月＝休みの日、太陽＝通常の日）。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if period != nil {
                        Button(role: .destructive) {
                            showingDeleteConfirm = true
                        } label: {
                            Label("この期間を削除", systemImage: "trash")
                        }
                    }
                }
                .padding()
            }
            .navigationTitle(period == nil ? "期間を追加" : "期間を編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(overlapsExisting)
                }
            }
            .confirmationDialog("この期間を削除しますか？",
                                isPresented: $showingDeleteConfirm,
                                titleVisibility: .visible) {
                Button("削除", role: .destructive) {
                    if let period { onDelete(period.id) }
                    dismiss()
                }
                Button("キャンセル", role: .cancel) {}
            }
        }
    }

    @ViewBuilder
    private func dayCell(_ day: Date) -> some View {
        let key = DayTypeCalendar.dayKey(for: day)
        let inDraft = draft.contains(dayKey: key)
        let registered = registeredKind(on: day)
        let isHoliday = DayTypeCalendar.isJapaneseHoliday(day)
        Button { tap(day) } label: {
            VStack(spacing: 1) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.body)
                    .fontWeight(inDraft ? .bold : .regular)
                    .foregroundStyle(inDraft ? Color.white
                                     : (isHoliday ? Color.red.opacity(0.85) : Color.primary))
                if let registered {
                    Image(systemName: registered == .rest ? "moon.fill" : "sun.max.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(inDraft ? Color.white.opacity(0.9)
                                         : (registered == .rest ? Color.indigo : Color.orange))
                } else {
                    Color.clear.frame(height: 8)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(inDraft ? themeColor
                        : (registered != nil ? Color.secondary.opacity(0.12) : Color.clear),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(calendar.component(.month, from: day))月\(calendar.component(.day, from: day))日\(isHoliday ? "、祝日" : "")\(registered.map { "、登録済み\($0.label)" } ?? "")\(inDraft ? "、選択中" : "")")
    }
}
