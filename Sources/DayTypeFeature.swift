import SwiftUI
import UIKit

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

/// 過ごし方 management screen, opened from 設定→動作→基本動作.
/// The tabs at the top are an icon-only 全体確認 tab, then
/// the active 過ごし方 (通常の日, 休みの日 and any the user
/// added; long-pressing an added style's tab opens its
/// editor, where it can be renamed and deleted); under the
/// tabs sit the selected
/// style's own settings (calendar destination and event title,
/// except 通常の日 which never registers to a calendar, and its
/// 通知開始時刻), then a month calendar for registering a span
/// of the selected style. Registering a span replaces the
/// overlapping part of any period already there. Registered
/// periods overlapping the displayed month are listed under the
/// calendar; tapping one switches to editing it. Adding,
/// changing and deleting keep this screen open. Unregistered
/// days follow the calendar (Saturdays, Sundays and Japanese
/// national holidays are 休みの日, other weekdays are 通常の日).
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
    /// Styles a task targets today (the caller judges this
    /// from today's task occurrences and their repeats). A
    /// style in here cannot be deleted today.
    var todayTargetKinds: Set<DayKind> = []
    /// How many enabled notification rules and time signals
    /// name only the given 過ごし方: deleting it turns
    /// those off, and the deletion confirmation shows the
    /// counts. Judged by the caller, who owns them.
    var notificationTargetCounts: (String)
        -> (rules: Int, timeSignals: Int) = { _ in (0, 0) }
    /// Called with a 過ごし方's id right after it is
    /// deleted, before the period change is handed over,
    /// so the caller can turn off the rules and time
    /// signals that named only it and rebuild the
    /// notification reservations from that state.
    var onDeleteStyle: (String) -> Void = { _ in }

    /// Every 過ごし方 record, logical deletions included, as
    /// last read from DayStyleStore. The tabs show the active
    /// ones; saves write the whole list back so a deleted
    /// record is never dropped by an unrelated edit here.
    @State private var styles: [DayStyle] =
        DayStyleStore.loadAll()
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
    /// Event-title draft for the selected style only; loaded
    /// when the tab changes and committed back to that style.
    @State private var eventTitleDraft = ""
    @FocusState private var eventTitleFocused: Bool
    /// 過ごし方ごとの通知開始時刻 as shown on this screen; a
    /// kind with no entry reads 「いつも通り」.
    @State private var notificationStarts:
        [DayKind: Int] = DayKindNotificationStartStore.load()
    @State private var editingStartKind: DayKind?
    /// The style being added (nil id yet) or renamed /
    /// recoloured in the editor sheet.
    @State private var styleEditorDraft: DayStyle?
    /// True while the leftmost icon tab shows the read-only
    /// calendar with every 過ごし方 reflected. Selecting a
    /// style tab returns to registering that style.
    @State private var showingOverview = false
    @State private var showingReplaceConfirm = false

    init(periods: Binding<[DayPeriodOverride]>,
         themeColor: Color = .teal,
         onChange: @escaping ([DayPeriodOverride],
                              [DayPeriodOverride])
            -> DayPeriodTaskReflectionPlan? = { _, _ in nil },
         onReflectTasks: @escaping (DayPeriodTaskReflectionPlan)
            -> Void = { _ in },
         onNotificationStartChange: @escaping () -> Void = {},
         todayTargetKinds: Set<DayKind> = [],
         notificationTargetCounts: @escaping (String)
            -> (rules: Int, timeSignals: Int) = { _ in (0, 0) },
         onDeleteStyle: @escaping (String) -> Void = { _ in }) {
        _periods = periods
        self.themeColor = themeColor
        self.onChange = onChange
        self.onReflectTasks = onReflectTasks
        self.onNotificationStartChange = onNotificationStartChange
        self.todayTargetKinds = todayTargetKinds
        self.notificationTargetCounts =
            notificationTargetCounts
        self.onDeleteStyle = onDeleteStyle
        let calendar = Calendar.current
        let today = DayBoundary.logicalDate(for: Date())
        _startDay = State(initialValue: today)
        _endDay = State(initialValue: today)
        _displayedMonth = State(initialValue: calendar.date(
            from: calendar.dateComponents([.year, .month], from: today)) ?? today)
    }

    private var calendar: Calendar { Calendar.current }

    private var activeStyles: [DayStyle] {
        styles.filter { !$0.isDeleted }
    }

    private func style(for kind: DayKind) -> DayStyle? {
        styles.first { $0.id == kind.rawValue }
    }

    private var selectedStyle: DayStyle? {
        style(for: kind)
    }

    private var normalStyleName: String {
        style(for: .normal)?.name ?? "通常の日"
    }

    private var restStyleName: String {
        style(for: .rest)?.name ?? "休みの日"
    }

    /// Writes the whole list (deleted records included) and
    /// reads it back, so the tabs and every label on this
    /// screen follow the stored names, colours and marks.
    private func saveStyles(_ updated: [DayStyle]) {
        DayStyleStore.saveAll(updated)
        styles = DayStyleStore.loadAll()
    }

    private func updateStyle(
        id: String, _ change: (inout DayStyle) -> Void
    ) {
        var updated = styles
        guard let index = updated.firstIndex(
            where: { $0.id == id }) else { return }
        change(&updated[index])
        saveStyles(updated)
    }

    private var draft: DayPeriodOverride {
        DayPeriodOverride(id: editingID ?? UUID(),
                          startDay: startDay, endDay: endDay, kind: kind)
    }

    /// Periods (other than the one being edited) that the
    /// selected span overlaps. Saving replaces the
    /// overlapping part of each of these; the parts outside
    /// the span stay registered as they were.
    private var overlappingPeriods: [DayPeriodOverride] {
        guard hasSelection else { return [] }
        return periods.filter {
            $0.id != editingID && $0.overlaps(draft)
        }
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
        if kind != period.kind {
            commitEventTitle()
        }
        hasSelection = true
        editingID = period.id
        kind = period.kind
        startDay = period.startDay ?? startDay
        endDay = period.endDay ?? endDay
        pickingEnd = false
        loadSelectedStyleSettings()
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
        syncCalendar([(period, nil)])
    }

    /// The app-side registration is already saved; a calendar
    /// failure is only reported, never rolled back. Pairs run
    /// in order, so a replaced period's remaining part is put
    /// back before the new span is added over it.
    private func syncCalendar(
        _ pairs: [(DayPeriodOverride?, DayPeriodOverride?)]
    ) {
        guard !pairs.isEmpty else { return }
        Task {
            var firstFailure: String?
            for (oldPeriod, newPeriod) in pairs {
                if let failure = await HolidayCalendarService
                    .shared.sync(oldPeriod: oldPeriod,
                                 newPeriod: newPeriod),
                   firstFailure == nil {
                    firstFailure = failure
                }
            }
            if let firstFailure {
                calendarFailure = firstFailure
            }
            refreshDestinationStatus()
        }
    }

    private func refreshDestinationStatus() {
        guard let selectedStyle else {
            destinationStatus = .unselected
            return
        }
        destinationStatus = HolidayCalendarService.shared
            .destinationStatus(for: selectedStyle)
    }

    /// Loads the selected style's event-title draft and
    /// destination state into the rows under the tabs.
    private func loadSelectedStyleSettings() {
        eventTitleDraft = selectedStyle?.eventTitle ?? ""
        refreshDestinationStatus()
    }

    /// Saves the event-title draft onto the given style,
    /// the only place it is kept. An empty title stays
    /// empty: the calendar side then uses the style's
    /// name (休みの日 uses its 休暇 default).
    private func commitEventTitle(for kind: DayKind) {
        guard kind != .normal,
              let style = style(for: kind) else { return }
        let title = eventTitleDraft.trimmingCharacters(
            in: .whitespacesAndNewlines)
        if style.eventTitle != title {
            updateStyle(id: style.id) { $0.eventTitle = title }
        }
    }

    private func commitEventTitle() {
        commitEventTitle(for: kind)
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
            refreshDestinationStatus()
        }
    }

    /// The 過ごし方 tabs: every active style in registration
    /// order, with its own mark and colour, plus the entrance
    /// for adding one. Selecting a tab selects that style for
    /// the settings below and for the span being registered.
    @ViewBuilder
    private var styleTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    commitEventTitle()
                    showingOverview = true
                } label: {
                    Image(systemName: "calendar")
                        .font(.subheadline.weight(
                            showingOverview
                                ? .semibold : .regular))
                        .foregroundStyle(showingOverview
                            ? Color.white : Color.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(showingOverview
                            ? themeColor
                            : Color.secondary.opacity(0.12),
                            in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "全体確認\(showingOverview ? "、選択中" : "")")
                .accessibilityAddTraits(
                    showingOverview
                        ? [.isButton, .isSelected] : .isButton)
                ForEach(activeStyles) { style in
                    let selected = !showingOverview
                        && kind.rawValue == style.id
                    Button {
                        selectStyle(style)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: style.symbol)
                                .font(.caption.weight(.semibold))
                            Text(style.name)
                                .lineLimit(1)
                        }
                        .font(.subheadline.weight(
                            selected ? .semibold : .regular))
                        .foregroundStyle(selected
                            ? Color.white : Color.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(selected
                            ? Color(hex: style.colorHex)
                            : Color.secondary.opacity(0.12),
                            in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        "\(style.name)\(selected ? "、選択中" : "")")
                    .accessibilityAddTraits(
                        selected ? [.isButton, .isSelected]
                                 : .isButton)
                    .accessibilityHint(style.isBuiltIn
                        ? ""
                        : "長押しで名前・色・印の変更と削除")
                    .simultaneousGesture(
                        LongPressGesture().onEnded { _ in
                            guard !style.isBuiltIn else {
                                return
                            }
                            commitEventTitle()
                            styleEditorDraft = style
                        })
                }
                Button {
                    commitEventTitle()
                    styleEditorDraft = DayStyle(
                        id: "", name: "",
                        colorHex: "14B8A6", symbol: "star.fill")
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.caption.weight(.semibold))
                        Text("追加")
                            .lineLimit(1)
                    }
                    .font(.subheadline)
                    .foregroundStyle(themeColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(themeColor.opacity(0.12),
                                in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("過ごし方を追加")
            }
            .padding(.vertical, 2)
        }
    }

    private func selectStyle(_ style: DayStyle) {
        if showingOverview {
            showingOverview = false
            if kind.rawValue == style.id {
                loadSelectedStyleSettings()
                return
            }
        }
        guard kind.rawValue != style.id else { return }
        commitEventTitle()
        kind = DayKind(styleID: style.id)
        loadSelectedStyleSettings()
    }

    /// The selected style's own settings, under its tab: its
    /// calendar destination and event title (通常の日 has
    /// neither, as it is the unregistered-day handling), its
    /// 通知開始時刻 and, for a user-added style only, the
    /// entrances to rename / recolour it and to delete it.
    /// 通常の日／休みの日 keep their fixed name, colour and
    /// mark and cannot be deleted. These live only here,
    /// never also on another settings screen.
    @ViewBuilder
    private var selectedStyleSection: some View {
        if let style = selectedStyle {
            VStack(alignment: .leading, spacing: 8) {
                if style.canRegisterToCalendar {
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
                                        name: HolidayCalendarService
                                            .shared.destinationName(
                                                for: style))
                                        ? Color.orange
                                        : Color.secondary)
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
                        TextField(
                            HolidayCalendarService.shared
                                .eventTitle(for: style),
                            text: $eventTitleDraft)
                            .multilineTextAlignment(.trailing)
                            .focused($eventTitleFocused)
                            .submitLabel(.done)
                            .onSubmit { commitEventTitle() }
                            .onChange(of: eventTitleFocused) {
                                _, focused in
                                if !focused { commitEventTitle() }
                            }
                    }

                    SettingsExplanationView("カレンダー登録：期間の変更を終日予定へ反映します。登録先を選ぶと、\(style.name)の期間を追加・変更・削除したときに、そのカレンダーへ1日ごとの終日予定として反映します。すでに登録済みの期間はまとめて入れません。")
                }

                Button {
                    editingStartKind = kind
                } label: {
                    HStack(spacing: 8) {
                        Text("通知開始時刻")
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
                    "\(style.name)の通知開始時刻、\(notificationStarts[kind].map { String(format: "%d時%02d分", $0 / 60, $0 % 60) } ?? "いつも通り")。タップで選ぶ")

                Text("未完了通知だけをその時刻まで止めます。時報とリマインダーは今まで通りです。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

            }
            .padding(12)
            .background(Color.secondary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 10))
        }
    }

    /// Deleting a user-added 過ごし方 from its editor
    /// (tab long-press): the editor confirms with what goes
    /// away, or refuses while a task targets it today; the
    /// record is kept as a logical deletion and its
    /// registered periods (past and future alike) are
    /// released through the same onChange path as any
    /// other period change.
    private func deleteStyle(_ style: DayStyle) {
        let removedPeriods = periods.filter {
            $0.kind.rawValue == style.id
        }
        let oldPeriods = periods
        periods.removeAll { $0.kind.rawValue == style.id }
        if let editingID,
           removedPeriods.contains(where: { $0.id == editingID }) {
            self.editingID = nil
            pickingEnd = false
            hasSelection = false
        }
        DayStyleStore.softDelete(id: style.id)
        // Rules and time signals naming only this style
        // could never take effect again once its periods
        // are released, so they are turned off here (the
        // target itself stays, to be chosen again in
        // their editors). Tag targets and repeats are
        // not touched.
        onDeleteStyle(style.id)
        styles = DayStyleStore.loadAll()
        if kind.rawValue == style.id {
            kind = .rest
        }
        loadSelectedStyleSettings()
        pendingReflection = onChange(oldPeriods, periods)
        syncCalendar(removedPeriods.map { ($0, nil) })
    }

    private func deleteStyleMessage(
        _ style: DayStyle
    ) -> String {
        let periodCount = periods.filter {
            $0.kind.rawValue == style.id
        }.count
        var sentences = [
            "「\(style.name)」は、通知ルール・タグ・時報・繰り返しの選択肢に出なくなります。"
        ]
        if periodCount > 0 {
            sentences.append(
                "登録済みの期間\(periodCount)件は、過去・未来の分も含めて解除されます（カレンダーへ入れた予定も消えます）。")
        } else {
            sentences.append("登録済みの期間はありません。")
        }
        let counts = notificationTargetCounts(style.id)
        if counts.rules > 0 || counts.timeSignals > 0 {
            var parts: [String] = []
            if counts.rules > 0 {
                parts.append("通知ルール\(counts.rules)件")
            }
            if counts.timeSignals > 0 {
                parts.append("時報\(counts.timeSignals)件")
            }
            sentences.append(
                "「\(style.name)だけ」を対象にした"
                + parts.joined(separator: "と")
                + "はオフになります（対象は残るので、編集画面で別の過ごし方を選び直してオンに戻せます）。")
        }
        sentences.append(
            "記録は残るため、過去の表示では名前がそのまま出ます。")
        return sentences.joined()
    }

    /// The parts of `period` outside `span`: none, one, or
    /// the two sides of a span registered over its middle.
    /// The first remaining part keeps the period's id, so it
    /// stays the same registration; a second part is a new
    /// registration of the same style.
    private func remainders(
        of period: DayPeriodOverride,
        outside span: DayPeriodOverride
    ) -> [DayPeriodOverride] {
        func dayKey(offsetFrom key: String,
                    by days: Int) -> String? {
            guard let date = DayTypeCalendar.date(
                    forDayKey: key),
                  let moved = calendar.date(
                    byAdding: .day, value: days, to: date)
            else { return nil }
            return DayTypeCalendar.dayKey(for: moved)
        }
        var parts: [DayPeriodOverride] = []
        if period.startDayKey < span.startDayKey,
           let endKey = dayKey(offsetFrom: span.startDayKey,
                               by: -1) {
            parts.append(DayPeriodOverride(
                id: period.id,
                startDayKey: period.startDayKey,
                endDayKey: endKey, kind: period.kind))
        }
        if span.endDayKey < period.endDayKey,
           let startKey = dayKey(offsetFrom: span.endDayKey,
                                 by: 1) {
            parts.append(DayPeriodOverride(
                id: parts.isEmpty ? period.id : UUID(),
                startDayKey: startKey,
                endDayKey: period.endDayKey,
                kind: period.kind))
        }
        return parts
    }

    /// Overlapping registrations that saving would actually
    /// change: a different, non-通常の日 style already
    /// scheduled over part of the span. Re-registering the
    /// same style, or replacing 通常の日 only, needs no
    /// confirmation; anything else is confirmed first, so a
    /// scheduled 休みの日 or added style is never replaced
    /// silently.
    private var periodsNeedingReplaceConfirm:
        [DayPeriodOverride] {
        overlappingPeriods.filter {
            $0.kind != kind && $0.kind != .normal
        }
    }

    private var replaceConfirmMessage: String {
        let lines = periodsNeedingReplaceConfirm.map {
            "\(dayPeriodRangeText($0))の\($0.kind.label)"
        }
        return "重なっている分（"
            + lines.joined(separator: "、")
            + "）を\(kind.label)に置き換えます。"
            + "重なっていない分はそのまま残ります。"
    }

    private func requestSave() {
        guard hasSelection else { return }
        if periodsNeedingReplaceConfirm.isEmpty {
            save()
        } else {
            showingReplaceConfirm = true
        }
    }

    private func save() {
        guard hasSelection else { return }
        commitEventTitle()
        let saved = draft
        let oldPeriods = periods
        let oldPeriod = periods.first { $0.id == saved.id }
        var syncPairs: [(DayPeriodOverride?,
                         DayPeriodOverride?)] = []
        // Overlapping registrations are replaced over the
        // overlapping part only; what lies outside the span
        // stays, and its calendar events are taken out and
        // put back only where the span actually covers them.
        for period in overlappingPeriods {
            let parts = remainders(of: period, outside: saved)
            periods.removeAll { $0.id == period.id }
            periods.append(contentsOf: parts)
            syncPairs.append((period, parts.first))
            for part in parts.dropFirst() {
                syncPairs.append((nil, part))
            }
        }
        if let index = periods.firstIndex(
            where: { $0.id == saved.id }) {
            periods[index] = saved
        } else {
            periods.append(saved)
        }
        periods.sort { $0.startDayKey < $1.startDayKey }
        syncPairs.append((oldPeriod, saved))
        pendingReflection = onChange(oldPeriods, periods)
        resetToNew()
        syncCalendar(syncPairs)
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

    /// Month header, weekday row and day grid, shared by
    /// the registering calendar and the read-only overview
    /// so the two never drift apart.
    @ViewBuilder
    private func monthCalendar<Cell: View>(
        @ViewBuilder cell: @escaping (Date) -> Cell
    ) -> some View {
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
                        cell(day)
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
    }

    /// Read-only overview: every day shows the 過ごし方 it
    /// counts as (registered periods, otherwise 土日・祝日
    /// are 休みの日 and other weekdays 通常の日, judged by
    /// the same DayTypeCalendar path as everywhere else),
    /// in that style's colour and mark. Nothing here edits.
    @ViewBuilder
    private var overviewSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            monthCalendar { day in
                overviewDayCell(day)
            }

            ForEach(activeStyles) { style in
                HStack(spacing: 6) {
                    Image(systemName: style.symbol)
                        .foregroundStyle(
                            Color(hex: style.colorHex))
                    Text(style.name)
                        .font(.caption)
                    Spacer(minLength: 0)
                }
            }

            Text("全体確認です。ここでは編集できません。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func overviewDayCell(_ day: Date) -> some View {
        let effective = DayTypeCalendar.kind(
            for: day, overrides: periods)
        let effectiveStyle = style(for: effective)
        let isHoliday = DayTypeCalendar.isJapaneseHoliday(day)
        VStack(spacing: 1) {
            Text("\(calendar.component(.day, from: day))")
                .font(.body)
                .foregroundStyle(isHoliday
                    ? Color.red.opacity(0.85) : Color.primary)
            if let effectiveStyle {
                Image(systemName: effectiveStyle.symbol)
                    .font(.system(size: 8))
                    .foregroundStyle(
                        Color(hex: effectiveStyle.colorHex))
            } else {
                Color.clear.frame(height: 8)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(effectiveStyle.map {
            Color(hex: $0.colorHex).opacity(0.16)
        } ?? Color.clear,
                    in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(calendar.component(.month, from: day))月\(calendar.component(.day, from: day))日\(isHoliday ? "、祝日" : "")、\(effective.label)")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    SettingsExplanationView("過ごし方の決まり方：未登録日は土日・祝日と平日で決まります。登録していない日は、土日と祝日が\(restStyleName)、それ以外の平日が\(normalStyleName)です。年末年始など、自分の予定に合わせて期間を登録できます。")

                    styleTabs

                    if showingOverview {
                        overviewSection
                    } else {
                    selectedStyleSection

                    monthCalendar { day in
                        dayCell(day)
                    }

                    Text(!hasSelection
                         ? "日をタップして選んでください。"
                         : pickingEnd
                         ? "終わりの日をタップしてください（同じ日でもう一度タップすると未選択に戻ります）。"
                         : "\(dayPeriodRangeText(draft))を\(kind.label)にします。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if !overlappingPeriods.isEmpty {
                        Text("登録済みの期間と重なっている分は、この期間に置き換えます。重なっていない分はそのまま残ります。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Button {
                        requestSave()
                    } label: {
                        Label(editingID == nil ? "この期間を追加" : "変更を保存",
                              systemImage: editingID == nil ? "plus" : "checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasSelection)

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

                    Text("色と印の付いた日は登録済みの期間です。色と印は過ごし方ごとの設定です。")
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
                                Image(systemName: style(for: period.kind)?.symbol ?? "calendar")
                                    .foregroundStyle(style(for: period.kind).map { Color(hex: $0.colorHex) } ?? Color.secondary)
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
                styles = DayStyleStore.loadAll()
                if selectedStyle == nil
                    || selectedStyle?.isDeleted == true {
                    kind = .rest
                }
                notificationStarts =
                    DayKindNotificationStartStore.load()
                loadSelectedStyleSettings()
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
                    hintName: selectedStyle.map {
                        HolidayCalendarService.shared
                            .destinationName(for: $0)
                    } ?? "",
                    selectedID: selectedStyle.map {
                        HolidayCalendarService.shared
                            .destinationID(for: $0)
                    } ?? ""
                ) { choice in
                    if let style = selectedStyle {
                        // The style itself is the only
                        // place its destination is kept,
                        // 休みの日 included.
                        updateStyle(id: style.id) {
                            $0.calendarDestinationID =
                                choice?.id ?? ""
                            $0.calendarDestinationName =
                                choice?.title ?? ""
                        }
                    }
                    refreshDestinationStatus()
                }
            }
            .sheet(item: $styleEditorDraft) { draft in
                DayStyleEditorView(
                    draft: draft,
                    existingNames: activeStyles
                        .filter { $0.id != draft.id }
                        .map(\.name),
                    deleteMessage: draft.isBuiltIn
                        || draft.id.isEmpty
                        ? nil : deleteStyleMessage(draft),
                    deleteBlocked: todayTargetKinds.contains(
                        DayKind(styleID: draft.id)),
                    onDelete: draft.isBuiltIn
                        || draft.id.isEmpty ? nil : {
                            commitEventTitle()
                            deleteStyle(draft)
                        }
                ) { name, colorHex, symbol in
                    if draft.id.isEmpty {
                        let style = DayStyle(
                            id: UUID().uuidString,
                            name: name, colorHex: colorHex,
                            symbol: symbol)
                        saveStyles(styles + [style])
                        kind = DayKind(styleID: style.id)
                        loadSelectedStyleSettings()
                    } else if !draft.isBuiltIn {
                        // The event title's default is the
                        // style's name: an empty title, or
                        // one still equal to the old name,
                        // follows the rename by staying /
                        // becoming empty. A title the user
                        // set to something else is theirs
                        // and is never overwritten.
                        updateStyle(id: draft.id) {
                            if $0.eventTitle == $0.name {
                                $0.eventTitle = ""
                            }
                            $0.name = name
                            $0.colorHex = colorHex
                            $0.symbol = symbol
                        }
                        if kind.rawValue == draft.id {
                            loadSelectedStyleSettings()
                        }
                    }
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
            .alert("登録済みの期間を置き換えますか？",
                   isPresented: $showingReplaceConfirm) {
                Button("置き換える") { save() }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text(replaceConfirmMessage)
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
        let registeredStyle = registered.flatMap {
            style(for: $0)
        }
        let draftColor = selectedStyle.map {
            Color(hex: $0.colorHex)
        } ?? themeColor
        let isHoliday = DayTypeCalendar.isJapaneseHoliday(day)
        Button { tap(day) } label: {
            VStack(spacing: 1) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.body)
                    .fontWeight(inDraft ? .bold : .regular)
                    .foregroundStyle(inDraft ? Color.white
                                     : (isHoliday ? Color.red.opacity(0.85) : Color.primary))
                if let registeredStyle {
                    Image(systemName: registeredStyle.symbol)
                        .font(.system(size: 8))
                        .foregroundStyle(inDraft ? Color.white.opacity(0.9)
                                         : Color(hex: registeredStyle.colorHex))
                } else {
                    Color.clear.frame(height: 8)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(inDraft ? draftColor
                        : (registeredStyle.map {
                            Color(hex: $0.colorHex).opacity(0.16)
                           } ?? Color.clear),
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
                    SettingsExplanationView("通知開始時刻：未完了通知だけ指定時刻まで止めます。\(kind.label)の未完了通知だけを止め、時報とリマインダーは今まで通りです。日替わり時刻より前の時刻は「いつも通り」と同じです。")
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

/// Editor for one 過ごし方's name, colour and mark, used both
/// for adding a style (empty id in the draft) and for
/// changing an existing one, 通常の日 and 休みの日 included.
/// Nothing is saved until 保存; the name must be non-empty
/// and different from every other active style's name, so
/// the choices elsewhere stay tellable apart.
struct DayStyleEditorView: View {
    @Environment(\.dismiss) private var dismiss

    var draft: DayStyle
    var existingNames: [String]
    /// Non-nil only for a user-added style being edited:
    /// the confirmation text for deleting it from here.
    var deleteMessage: String?
    var deleteBlocked: Bool = false
    var onDelete: (() -> Void)?
    var onSave: (String, String, String) -> Void

    @State private var showingDeleteConfirm = false
    @State private var showingDeleteBlocked = false

    @State private var name: String
    @State private var color: Color
    @State private var symbol: String

    /// Marks offered for a 過ごし方. The current mark is always
    /// among them when editing, even if it is not in this
    /// list (a style restored from elsewhere), so opening
    /// the editor never silently changes it.
    private static let offeredSymbols = [
        "sun.max.fill", "moon.fill", "star.fill",
        "heart.fill", "leaf.fill", "house.fill",
        "briefcase.fill", "book.fill", "gamecontroller.fill",
        "airplane", "cup.and.saucer.fill", "flag.fill",
        "music.note", "camera.fill", "gift.fill",
        "snowflake", "umbrella.fill", "bicycle"
    ]

    init(draft: DayStyle, existingNames: [String],
         deleteMessage: String? = nil,
         deleteBlocked: Bool = false,
         onDelete: (() -> Void)? = nil,
         onSave: @escaping (String, String, String) -> Void) {
        self.draft = draft
        self.existingNames = existingNames
        self.deleteMessage = deleteMessage
        self.deleteBlocked = deleteBlocked
        self.onDelete = onDelete
        self.onSave = onSave
        _name = State(initialValue: draft.name)
        _color = State(initialValue: Color(hex: draft.colorHex))
        _symbol = State(initialValue: draft.symbol)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var nameIsDuplicate: Bool {
        existingNames.contains(trimmedName)
    }

    private var symbols: [String] {
        Self.offeredSymbols.contains(draft.symbol)
            ? Self.offeredSymbols
            : [draft.symbol] + Self.offeredSymbols
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名前", text: $name)
                    if nameIsDuplicate {
                        Text("同じ名前の過ごし方があります。別の名前にしてください。")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("名前")
                }
                Section {
                    ColorPicker("色", selection: $color,
                                supportsOpacity: false)
                } header: {
                    Text("色")
                }
                Section {
                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible()),
                            count: 6),
                        spacing: 10
                    ) {
                        ForEach(symbols, id: \.self) { candidate in
                            Button {
                                symbol = candidate
                            } label: {
                                Image(systemName: candidate)
                                    .font(.title3)
                                    .foregroundStyle(
                                        symbol == candidate
                                            ? Color.white : color)
                                    .frame(maxWidth: .infinity,
                                           minHeight: 40)
                                    .background(
                                        symbol == candidate
                                            ? color
                                            : Color.secondary
                                                .opacity(0.10),
                                        in: RoundedRectangle(
                                            cornerRadius: 8))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                "印\(symbol == candidate ? "、選択中" : "")")
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("印")
                }
                if deleteMessage != nil {
                    Section {
                        Button(role: .destructive) {
                            if deleteBlocked {
                                showingDeleteBlocked = true
                            } else {
                                showingDeleteConfirm = true
                            }
                        } label: {
                            Label("この過ごし方を削除",
                                  systemImage: "trash")
                        }
                    }
                }
            }
            .alert("この過ごし方を削除しますか？",
                   isPresented: $showingDeleteConfirm) {
                Button("削除", role: .destructive) {
                    onDelete?()
                    dismiss()
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text(deleteMessage ?? "")
            }
            .alert("今日は削除できません",
                   isPresented: $showingDeleteBlocked) {
                Button("閉じる", role: .cancel) {}
            } message: {
                Text("今日は「\(draft.name)」が対象のタスクがあるため、今日は削除できません。明日以降に削除してください。")
            }
            .navigationTitle(draft.id.isEmpty
                ? "過ごし方を追加" : "名前・色・印を変更")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(trimmedName,
                               Self.hexString(for: color),
                               symbol)
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty
                              || nameIsDuplicate)
                }
            }
        }
    }

    /// The stored colour form ("RRGGBB"), matching how
    /// DayStyle carries it and Color(hex:) reads it back.
    private static func hexString(for color: Color) -> String {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green,
                              blue: &blue, alpha: &alpha)
        func byte(_ value: CGFloat) -> Int {
            min(max(Int((value * 255).rounded()), 0), 255)
        }
        return String(format: "%02X%02X%02X",
                      byte(red), byte(green), byte(blue))
    }
}
