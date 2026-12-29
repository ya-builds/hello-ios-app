import SwiftUI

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

/// 「通常の日／休みの日」 management screen, opened from
/// 設定→動作→基本動作. Picks a span on a month calendar (tap the
/// first day, then the last day) and whether the span is 通常の日 or
/// 休みの日. Registered periods overlapping the displayed month are
/// listed under the calendar; tapping one switches to editing it.
/// Adding, changing and deleting keep this screen open. Unregistered
/// days follow the calendar (Saturdays, Sundays and Japanese national
/// holidays are 休みの日, other weekdays are 通常の日).
struct DayPeriodManagementView: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var periods: [DayPeriodOverride]
    var themeColor: Color = .teal
    /// Called with the periods before and after each add,
    /// change or delete. Returns a plan when today's kind
    /// changed and reflecting it into today's tasks needs
    /// the user's choice, shown right away on this screen.
    var onChange: ([DayPeriodOverride], [DayPeriodOverride])
        -> DayPeriodTaskReflectionPlan? = { _, _ in nil }
    var onReflectTasks: (DayPeriodTaskReflectionPlan) -> Void = { _ in }
    /// Called after a 通知開始時刻 row is saved, so the
    /// caller can rebuild the notification reservations.
    var onNotificationStartChange: () -> Void = {}

    @State private var editingID: UUID?
    @State private var kind: DayKind = .rest
    @State private var startDay: Date
    @State private var endDay: Date
    /// True after the first tap of a new span, waiting for the last day.
    @State private var pickingEnd = false
    /// False after tapping the single selected day again: nothing is
    /// selected, the add/save button is disabled and no overlap
    /// warning shows.
    @State private var hasSelection = true
    @State private var displayedMonth: Date
    @State private var showingDeleteConfirm = false
    @State private var pendingReflection:
        DayPeriodTaskReflectionPlan?
    @State private var destinationStatus:
        HolidayCalendarDestinationStatus = .unselected
    @State private var showingCalendarPicker = false
    @State private var showingCalendarPermission = false
    @State private var calendarFailure: String?
    @State private var eventTitleDraft =
        HolidayCalendarSettings.eventTitle
    @FocusState private var eventTitleFocused: Bool
    /// 過ごし方ごとの通知開始時刻 as shown on this screen; a
    /// kind with no entry reads 「いつも通り」.
    @State private var notificationStarts:
        [DayKind: Int] = DayKindNotificationStartStore.load()
    @State private var editingStartKind: DayKind?

    init(periods: Binding<[DayPeriodOverride]>,
         themeColor: Color = .teal,
         onChange: @escaping ([DayPeriodOverride],
                              [DayPeriodOverride])
            -> DayPeriodTaskReflectionPlan? = { _, _ in nil },
         onReflectTasks: @escaping (DayPeriodTaskReflectionPlan)
            -> Void = { _ in },
         onNotificationStartChange: @escaping () -> Void = {}) {
        _periods = periods
        self.themeColor = themeColor
        self.onChange = onChange
        self.onReflectTasks = onReflectTasks
        self.onNotificationStartChange = onNotificationStartChange
        let calendar = Calendar.current
        let today = DayBoundary.logicalDate(for: Date())
        _startDay = State(initialValue: today)
        _endDay = State(initialValue: today)
        _displayedMonth = State(initialValue: calendar.date(
            from: calendar.dateComponents([.year, .month], from: today)) ?? today)
    }

    private var calendar: Calendar { Calendar.current }

    private var draft: DayPeriodOverride {
        DayPeriodOverride(id: editingID ?? UUID(),
                          startDay: startDay, endDay: endDay, kind: kind)
    }

    private var overlapsExisting: Bool {
        hasSelection && periods.contains { $0.id != editingID && $0.overlaps(draft) }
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

    /// Registered periods that overlap the displayed month.
    private var monthPeriods: [DayPeriodOverride] {
        guard let first = calendar.date(from: calendar.dateComponents([.year, .month], from: displayedMonth)),
              let range = calendar.range(of: .day, in: .month, for: displayedMonth),
              let last = calendar.date(byAdding: .day, value: range.count - 1, to: first) else {
            return []
        }
        let firstKey = DayTypeCalendar.dayKey(for: first)
        let lastKey = DayTypeCalendar.dayKey(for: last)
        return periods.filter { $0.startDayKey <= lastKey && $0.endDayKey >= firstKey }
    }

    private func registeredKind(on day: Date) -> DayKind? {
        let key = DayTypeCalendar.dayKey(for: day)
        return periods.last {
            $0.id != editingID && $0.contains(dayKey: key)
        }?.kind
    }

    private func tap(_ day: Date) {
        let day = calendar.startOfDay(for: day)
        // Tapping the single selected day again clears the selection
        // (and ends editing, keeping the registered period itself).
        if hasSelection, calendar.isDate(startDay, inSameDayAs: endDay),
           calendar.isDate(day, inSameDayAs: startDay) {
            hasSelection = false
            pickingEnd = false
            editingID = nil
            return
        }
        if !hasSelection {
            startDay = day
            endDay = day
            hasSelection = true
            pickingEnd = true
        } else if pickingEnd {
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

    private func load(_ period: DayPeriodOverride) {
        hasSelection = true
        editingID = period.id
        kind = period.kind
        startDay = period.startDay ?? startDay
        endDay = period.endDay ?? endDay
        pickingEnd = false
    }

    /// Back to a fresh, unselected state (after saving, deleting or
    /// tapping 新規に戻る). The registered periods are untouched.
    private func resetToNew() {
        editingID = nil
        pickingEnd = false
        hasSelection = false
    }

    /// The one deletion path (swipe and the edit-screen
    /// button both come here), so the calendar side cannot
    /// be removed by one entrance and left by the other.
    private func deletePeriod(_ period: DayPeriodOverride) {
        let oldPeriods = periods
        periods.removeAll { $0.id == period.id }
        if editingID == period.id {
            editingID = nil
            pickingEnd = false
            hasSelection = false
        }
        pendingReflection = onChange(oldPeriods, periods)
        syncCalendar(oldPeriod: period, newPeriod: nil)
    }

    /// The app-side registration is already saved; a calendar
    /// failure is only reported, never rolled back.
    private func syncCalendar(oldPeriod: DayPeriodOverride?,
                              newPeriod: DayPeriodOverride?) {
        Task {
            if let failure = await HolidayCalendarService.shared
                .sync(oldPeriod: oldPeriod, newPeriod: newPeriod) {
                calendarFailure = failure
            }
            destinationStatus = HolidayCalendarService.shared
                .destinationStatus()
        }
    }

    private func commitEventTitle() {
        let title = HolidayCalendarSettings
            .normalizedTitle(eventTitleDraft)
        eventTitleDraft = title
        AppSettings.set(.string(title),
                        for: .holidayCalendarEventTitle)
    }

    private func chooseDestination() {
        commitEventTitle()
        Task {
            if await HolidayCalendarService.shared
                .requestFullAccess() {
                showingCalendarPicker = true
            } else {
                showingCalendarPermission = true
            }
            destinationStatus = HolidayCalendarService.shared
                .destinationStatus()
        }
    }

    /// 過ごし方ごとの通知開始時刻: one row per 過ごし方, so a
    /// future user-added 過ごし方 carries the same row. The
    /// value is 「いつも通り」 or a time; tapping a row opens
    /// the editor. This setting lives only here, never also
    /// on the notification settings screen.
    @ViewBuilder
    private var notificationStartSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(DayKind.allCases) { kind in
                Button {
                    editingStartKind = kind
                } label: {
                    HStack(spacing: 8) {
                        Text("\(kind.label)の通知開始時刻")
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(notificationStarts[kind].map {
                            String(format: "%d:%02d",
                                   $0 / 60, $0 % 60)
                        } ?? "いつも通り")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "\(kind.label)の通知開始時刻、\(notificationStarts[kind].map { String(format: "%d時%02d分", $0 / 60, $0 % 60) } ?? "いつも通り")。タップで選ぶ")
            }

            Text("未完了通知だけをその時刻まで止めます。時報とリマインダーは今まで通りです。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var holidayCalendarSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                chooseDestination()
            } label: {
                HStack(spacing: 8) {
                    Text("登録先カレンダー")
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Text(destinationStatus.displayText)
                        .foregroundStyle(
                            destinationStatus == .missing(
                                name: HolidayCalendarSettings
                                    .destinationName)
                                ? Color.orange : Color.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                "登録先カレンダー、\(destinationStatus.displayText)。タップで選ぶ")

            HStack(spacing: 8) {
                Text("予定名")
                Spacer(minLength: 8)
                TextField("休暇", text: $eventTitleDraft)
                    .multilineTextAlignment(.trailing)
                    .focused($eventTitleFocused)
                    .submitLabel(.done)
                    .onSubmit { commitEventTitle() }
                    .onChange(of: eventTitleFocused) { _, focused in
                        if !focused { commitEventTitle() }
                    }
            }

            Text("登録先を選ぶと、休みの日を追加・変更・削除したときに、そのカレンダーへ1日ごとの終日予定として反映します。すでに登録済みの休みはまとめて入れません。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 10))
    }

    private func save() {
        guard hasSelection, !overlapsExisting else { return }
        commitEventTitle()
        let saved = draft
        let oldPeriods = periods
        let oldPeriod = periods.first { $0.id == saved.id }
        if let index = periods.firstIndex(where: { $0.id == saved.id }) {
            periods[index] = saved
        } else {
            periods.append(saved)
        }
        periods.sort { $0.startDayKey < $1.startDayKey }
        pendingReflection = onChange(oldPeriods, periods)
        resetToNew()
        syncCalendar(oldPeriod: oldPeriod, newPeriod: saved)
    }

    /// Short reflection explanation: only the non-zero
    /// counts get a sentence, the record/photo/points note
    /// only when something is deleted, and the 反映しない
    /// note only when something would be created.
    private func reflectionMessage(
        _ plan: DayPeriodTaskReflectionPlan
    ) -> String {
        var sentences: [String] = []
        if plan.createCount > 0 {
            sentences.append(
                "新しく対象になる今日のタスクを\(plan.createCount)件作成します。")
        }
        if plan.deleteCount > 0 {
            sentences.append(
                "不要になった未着手タスクを\(plan.deleteCount)件削除します。")
        }
        if plan.keepCount > 0 {
            sentences.append(
                "開始済み・編集済み・完了済みのタスク\(plan.keepCount)件は残します。")
        }
        if plan.deleteCount > 0 {
            sentences.append("記録・写真・ポイントは消えません。")
        }
        if plan.createCount > 0 {
            sentences.append("反映しない場合、その日分は作りません。")
        }
        return sentences.joined()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text("登録していない日は、土日と祝日が休みの日、それ以外の平日が通常の日です。年末年始など自分の予定に合わせて期間を登録できます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    notificationStartSection

                    holidayCalendarSection

                    Picker("種類", selection: $kind) {
                        ForEach(DayKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    VStack(spacing: 16) {
                    HStack {
                        Button {
                            if let prev = calendar.date(byAdding: .month, value: -1, to: displayedMonth) {
                                displayedMonth = prev
                            }
                        } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("前の月")
                        Spacer()
                        Text(verbatim: "\(calendar.component(.year, from: displayedMonth))年\(calendar.component(.month, from: displayedMonth))月")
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
                    }
                    .calendarMonthSwipe { delta in
                        if let moved = calendar.date(byAdding: .month, value: delta, to: displayedMonth) {
                            displayedMonth = moved
                        }
                    }

                    Text(!hasSelection
                         ? "日をタップして選んでください。"
                         : pickingEnd
                         ? "終わりの日をタップしてください（同じ日でもう一度タップすると未選択に戻ります）。"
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

                    Button {
                        save()
                    } label: {
                        Label(editingID == nil ? "この期間を追加" : "変更を保存",
                              systemImage: editingID == nil ? "plus" : "checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasSelection || overlapsExisting)

                    if editingID != nil {
                        HStack(spacing: 12) {
                            Button {
                                resetToNew()
                            } label: {
                                Label("新規に戻る", systemImage: "arrow.uturn.backward")
                            }
                            Spacer()
                            Button(role: .destructive) {
                                showingDeleteConfirm = true
                            } label: {
                                Label("この期間を削除", systemImage: "trash")
                            }
                        }
                        .font(.subheadline)
                    }

                    Text("色の付いた日は登録済みの期間です（月＝休みの日、太陽＝通常の日）。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Divider()

                    Text(verbatim: "\(calendar.component(.month, from: displayedMonth))月の登録")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if monthPeriods.isEmpty {
                        Text("この月にかかる登録はありません。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(monthPeriods) { period in
                            SwipeToDeleteRow(onDelete: { deletePeriod(period) }) {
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
                                if period.id == editingID {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(themeColor)
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(period.id == editingID
                                        ? themeColor.opacity(0.12)
                                        : Color.secondary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                load(period)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("\(dayPeriodRangeText(period))、\(period.kind.label)。タップで編集。左スワイプで削除")
                            .accessibilityAddTraits(.isButton)
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("過ごし方")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") {
                        commitEventTitle()
                        dismiss()
                    }
                }
            }
            .onDisappear { commitEventTitle() }
            .onAppear {
                notificationStarts =
                    DayKindNotificationStartStore.load()
                eventTitleDraft = HolidayCalendarSettings.eventTitle
                destinationStatus = HolidayCalendarService.shared
                    .destinationStatus()
            }
            .sheet(item: $editingStartKind) { kind in
                DayKindNotificationStartEditor(
                    kind: kind,
                    minutes: notificationStarts[kind]
                ) { minutes in
                    DayKindNotificationStartStore.set(
                        minutes: minutes, for: kind)
                    notificationStarts =
                        DayKindNotificationStartStore.load()
                    onNotificationStartChange()
                }
            }
            .sheet(isPresented: $showingCalendarPicker) {
                HolidayCalendarPickerView(
                    selectedID: HolidayCalendarSettings.destinationID
                ) { choice in
                    if let choice {
                        HolidayCalendarSettings.setDestination(
                            id: choice.id, name: choice.title)
                    } else {
                        HolidayCalendarSettings.clearDestination()
                    }
                    destinationStatus = HolidayCalendarService.shared
                        .destinationStatus()
                }
            }
            .holidayCalendarPermissionAlert(
                isPresented: $showingCalendarPermission)
            .alert("カレンダーへ反映できませんでした",
                   isPresented: Binding(
                    get: { calendarFailure != nil },
                    set: { if !$0 { calendarFailure = nil } })) {
                Button("閉じる", role: .cancel) {}
            } message: {
                Text(calendarFailure ?? "")
            }
            .alert(
                "今日の区分が変わりました",
                isPresented: Binding(
                    get: { pendingReflection != nil },
                    set: { if !$0 { pendingReflection = nil } })) {
                Button("タスクへ反映する") {
                    if let plan = pendingReflection {
                        pendingReflection = nil
                        onReflectTasks(plan)
                    }
                }
                Button("反映しない", role: .cancel) {
                    pendingReflection = nil
                }
            } message: {
                if let plan = pendingReflection {
                    Text(reflectionMessage(plan))
                }
            }
            .alert("この期間を削除しますか？",
                   isPresented: $showingDeleteConfirm) {
                Button("削除", role: .destructive) {
                    if let period = periods.first(
                        where: { $0.id == editingID }) {
                        deletePeriod(period)
                    } else {
                        resetToNew()
                    }
                }
                Button("キャンセル", role: .cancel) {}
            }
        }
    }

    @ViewBuilder
    private func dayCell(_ day: Date) -> some View {
        let key = DayTypeCalendar.dayKey(for: day)
        let inDraft = hasSelection && draft.contains(dayKey: key)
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

/// Horizontal swipe over a calendar table to move months: left swipe
/// is the next month (+1), right swipe the previous month (-1). Only
/// clearly horizontal drags count, so vertical scrolling and taps on
/// the day cells keep working. Shared by the record calendar and the
/// 通常の日／休みの日 calendar.
extension View {
    func calendarMonthSwipe(onSwipe: @escaping (Int) -> Void) -> some View {
        simultaneousGesture(
            DragGesture(minimumDistance: 40)
                .onEnded { value in
                    let width = value.translation.width
                    let height = value.translation.height
                    guard abs(width) > 60, abs(width) > abs(height) * 1.5 else { return }
                    onSwipe(width < 0 ? 1 : -1)
                }
        )
    }
}

/// Left-swipe-to-delete row for lists that live inside a ScrollView
/// (where List swipe actions are unavailable). A short left swipe
/// reveals the delete button; a long one deletes right away.
struct SwipeToDeleteRow<Content: View>: View {
    var onDelete: () -> Void
    @ViewBuilder var content: () -> Content

    @State private var offset: CGFloat = 0
    @State private var revealed = false

    private let buttonWidth: CGFloat = 72

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(role: .destructive) {
                onDelete()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "trash")
                    Text("削除").font(.caption2)
                }
                .foregroundStyle(.white)
                .frame(width: buttonWidth)
                .frame(maxHeight: .infinity)
                .background(Color.red, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .opacity(offset < -4 ? 1 : 0)
            .accessibilityLabel("削除")

            content()
                .offset(x: offset)
        }
        .clipped()
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onChanged { value in
                    let width = value.translation.width
                    let height = value.translation.height
                    guard abs(width) > abs(height) else { return }
                    let base: CGFloat = revealed ? -buttonWidth : 0
                    offset = min(0, max(-buttonWidth * 2.4, base + width))
                }
                .onEnded { value in
                    let width = value.translation.width
                    let height = value.translation.height
                    guard abs(width) > abs(height) else {
                        withAnimation(.easeOut(duration: 0.18)) { offset = revealed ? -buttonWidth : 0 }
                        return
                    }
                    if offset < -buttonWidth * 2 {
                        onDelete()
                        offset = 0
                        revealed = false
                    } else if offset < -buttonWidth / 2 {
                        revealed = true
                        withAnimation(.easeOut(duration: 0.18)) { offset = -buttonWidth }
                    } else {
                        revealed = false
                        withAnimation(.easeOut(duration: 0.18)) { offset = 0 }
                    }
                }
        )
    }
}

/// Editor for one 過ごし方's 通知開始時刻: 「いつも通り」 or a
/// time, picked with the same hour-and-minute picker the
/// other time settings use. Nothing is saved until 保存;
/// when no time is stored yet the picker starts at the
/// current time, which is only the picker's starting point,
/// not a chosen value.
struct DayKindNotificationStartEditor: View {
    @Environment(\.dismiss) private var dismiss

    var kind: DayKind
    var onSave: (Int?) -> Void

    @State private var specifiesTime: Bool
    @State private var time: Date

    init(kind: DayKind, minutes: Int?,
         onSave: @escaping (Int?) -> Void) {
        self.kind = kind
        self.onSave = onSave
        _specifiesTime = State(initialValue: minutes != nil)
        let calendar = Calendar.current
        _time = State(initialValue: minutes.flatMap {
            calendar.date(
                bySettingHour: $0 / 60, minute: $0 % 60,
                second: 0, of: Date())
        } ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("通知開始時刻",
                           selection: $specifiesTime) {
                        Text("いつも通り").tag(false)
                        Text("時刻を指定").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if specifiesTime {
                        DatePicker(
                            "通知開始時刻", selection: $time,
                            displayedComponents: .hourAndMinute)
                    }
                } footer: {
                    Text("\(kind.label)の未完了通知だけを、指定した時刻まで止めます。時報とリマインダーは今まで通りです。日替わり時刻より前の時刻は「いつも通り」と同じです。")
                }
            }
            .navigationTitle("\(kind.label)の通知開始時刻")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if specifiesTime {
                            let parts = Calendar.current
                                .dateComponents(
                                    [.hour, .minute], from: time)
                            onSave((parts.hour ?? 0) * 60
                                   + (parts.minute ?? 0))
                        } else {
                            onSave(nil)
                        }
                        dismiss()
                    }
                }
            }
        }
    }
}
