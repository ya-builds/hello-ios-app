import EventKit
import SwiftUI
import UIKit

/// 休みの日のカレンダー登録. Only days the user registered
/// as 休みの日 are written, one all-day event per day, and
/// only when the period is added, changed or deleted.
/// Events this app created carry the marker in their notes;
/// matching is by destination calendar + marker + that day,
/// never by title, and no event/calendar identifier is ever
/// written to a backup (the calendar name travels instead,
/// and the destination is chosen again on restore).
enum HolidayCalendarSettings {
    static let marker = "毎日ちょっとずつで登録"

    static var eventTitle: String {
        normalizedTitle(AppSettings.string(.holidayCalendarEventTitle))
    }

    static func normalizedTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(
            in: .whitespacesAndNewlines)
        return trimmed.isEmpty
            ? AppSettings.defaultString(.holidayCalendarEventTitle)
            : trimmed
    }

    /// Device-local destination. The identifier never leaves
    /// this device; the name is kept for display and backup.
    static var destinationID: String {
        AppSettings.string(.holidayCalendarID)
    }

    static var destinationName: String {
        AppSettings.string(.holidayCalendarName)
    }

    static func setDestination(id: String, name: String) {
        AppSettings.set(.string(id), for: .holidayCalendarID)
        AppSettings.set(.string(name), for: .holidayCalendarName)
    }

    static func clearDestination() {
        setDestination(id: "", name: "")
    }
}

struct HolidayCalendarChoice: Identifiable {
    var calendar: EKCalendar
    var id: String { calendar.calendarIdentifier }
    var title: String { calendar.title }
    var sourceTitle: String { calendar.source.title }
}

enum HolidayCalendarDestinationStatus: Equatable {
    case unselected
    case selected(name: String)
    /// Chosen before, but gone or read-only now.
    case missing(name: String)
    /// Chosen before, but calendar access is not granted,
    /// so the destination cannot be checked.
    case noPermission(name: String)

    var displayText: String {
        switch self {
        case .unselected:
            return "未選択"
        case .selected(let name), .noPermission(let name):
            return name.isEmpty ? "選択済み" : name
        case .missing:
            return "見つかりません"
        }
    }
}

@MainActor
final class HolidayCalendarService {
    static let shared = HolidayCalendarService()

    private let store = EKEventStore()

    private init() {}

    var hasFullAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    /// True when access was refused (or only write-only was
    /// granted): the app cannot ask again, so the user is
    /// guided to the system settings instead.
    var accessRefused: Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .denied, .restricted, .writeOnly:
            return true
        case .notDetermined, .fullAccess:
            return false
        @unknown default:
            return true
        }
    }

    func requestFullAccess() async -> Bool {
        if hasFullAccess { return true }
        guard !accessRefused else { return false }
        return (try? await store.requestFullAccessToEvents()) ?? false
    }

    /// Writable calendars, with ones sharing the hint name
    /// (from a backup) first so they are easy to spot.
    func writableChoices(hintName: String) -> [HolidayCalendarChoice] {
        guard hasFullAccess else { return [] }
        return store.calendars(for: .event)
            .filter(\.allowsContentModifications)
            .map(HolidayCalendarChoice.init)
            .sorted { lhs, rhs in
                let lhsHint = !hintName.isEmpty && lhs.title == hintName
                let rhsHint = !hintName.isEmpty && rhs.title == hintName
                if lhsHint != rhsHint { return lhsHint }
                if lhs.title != rhs.title { return lhs.title < rhs.title }
                return lhs.sourceTitle < rhs.sourceTitle
            }
    }

    func destinationStatus() -> HolidayCalendarDestinationStatus {
        destinationStatus(
            for: DayStyleStore.style(id: "rest") ?? .rest)
    }

    /// The destination state of one 過ごし方. The rest day
    /// falls back to the older single-destination settings
    /// until its own destination is stored on the style.
    func destinationStatus(
        for style: DayStyle
    ) -> HolidayCalendarDestinationStatus {
        let id = destinationID(for: style)
        guard !id.isEmpty else { return .unselected }
        let name = destinationName(for: style)
        guard hasFullAccess else { return .noPermission(name: name) }
        guard let calendar = writableCalendar(id: id) else {
            return .missing(name: name)
        }
        return .selected(name: calendar.title)
    }

    func destinationID(for style: DayStyle) -> String {
        if !style.calendarDestinationID.isEmpty {
            return style.calendarDestinationID
        }
        return style.id == "rest"
            ? HolidayCalendarSettings.destinationID : ""
    }

    func destinationName(for style: DayStyle) -> String {
        if !style.calendarDestinationName.isEmpty {
            return style.calendarDestinationName
        }
        return style.id == "rest"
            ? HolidayCalendarSettings.destinationName : ""
    }

    func eventTitle(for style: DayStyle) -> String {
        let title = style.eventTitle.trimmingCharacters(
            in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        return style.id == "rest"
            ? HolidayCalendarSettings.eventTitle : style.name
    }

    /// The notes marker of one 過ごし方. The rest day keeps
    /// the plain marker its events already carry; other
    /// styles carry their id, so removing one style's day
    /// never removes another style's event.
    func marker(for style: DayStyle) -> String {
        style.id == "rest"
            ? HolidayCalendarSettings.marker
            : "\(HolidayCalendarSettings.marker):\(style.id)"
    }

    private func writableCalendar(id: String) -> EKCalendar? {
        store.calendars(for: .event).first {
            $0.calendarIdentifier == id
                && $0.allowsContentModifications
        }
    }

    /// Applies one period operation to the destination
    /// calendars: days that became a registered 過ごし方
    /// are created in that style's destination (when no
    /// marked event is there yet), days that stopped being
    /// it have that style's marked events removed, and
    /// unchanged days are not touched. 通常の日 is the
    /// unregistered-day handling and never registers.
    /// Returns a failure message, or nil when there was
    /// nothing to do or it worked. The app-side
    /// registration is already saved by the caller.
    func sync(oldPeriod: DayPeriodOverride?,
              newPeriod: DayPeriodOverride?) async -> String? {
        // (style, added days, removed days) per style, so a
        // change from one style to another removes from the
        // old destination and adds to the new one.
        var work: [(DayStyle, Set<String>, Set<String>)] = []
        let oldStyle = oldPeriod.flatMap {
            DayStyleStore.style(id: $0.kind.rawValue)
        }
        let newStyle = newPeriod.flatMap {
            DayStyleStore.style(id: $0.kind.rawValue)
        }
        if let oldStyle, oldStyle.canRegisterToCalendar {
            let removed = dayKeys(oldPeriod).subtracting(
                newStyle?.id == oldStyle.id
                    ? dayKeys(newPeriod) : [])
            if !removed.isEmpty {
                work.append((oldStyle, [], removed))
            }
        }
        if let newStyle, newStyle.canRegisterToCalendar {
            let added = dayKeys(newPeriod).subtracting(
                oldStyle?.id == newStyle.id
                    ? dayKeys(oldPeriod) : [])
            if !added.isEmpty {
                work.append((newStyle, added, []))
            }
        }
        guard !work.isEmpty else { return nil }
        var failed = false
        var needsPermission = false
        var missingDestination = false
        for (style, addedDays, removedDays) in work {
            let destinationID = destinationID(for: style)
            guard !destinationID.isEmpty else { continue }
            guard hasFullAccess else {
                needsPermission = true
                continue
            }
            guard let calendar = writableCalendar(
                id: destinationID) else {
                missingDestination = true
                continue
            }
            for dayKey in removedDays.sorted() {
                for event in markedEvents(
                    on: dayKey, in: calendar,
                    marker: marker(for: style)) {
                    do {
                        try store.remove(
                            event, span: .thisEvent,
                            commit: true)
                    } catch {
                        failed = true
                    }
                }
            }
            for dayKey in addedDays.sorted() {
                guard markedEvents(
                    on: dayKey, in: calendar,
                    marker: marker(for: style)).isEmpty,
                      let day = DayTypeCalendar.date(
                        forDayKey: dayKey)
                else { continue }
                let event = EKEvent(eventStore: store)
                event.calendar = calendar
                event.title = eventTitle(for: style)
                event.isAllDay = true
                event.startDate = day
                event.endDate = day
                event.notes = marker(for: style)
                event.alarms = []
                do {
                    try store.save(
                        event, span: .thisEvent, commit: true)
                } catch {
                    failed = true
                }
            }
        }
        if needsPermission {
            return "カレンダーへの許可がないため、カレンダーへ反映できませんでした。アプリ側の登録は保存されています。"
        }
        if missingDestination {
            return "登録先カレンダーが見つかりませんでした。アプリ側の登録は保存されています。登録先を選び直してください。"
        }
        return failed
            ? "カレンダーへ反映できない日がありました。アプリ側の登録は保存されています。"
            : nil
    }

    private func dayKeys(
        _ period: DayPeriodOverride?
    ) -> Set<String> {
        guard let period,
              let start = period.startDay,
              let end = period.endDay else {
            return []
        }
        var keys: Set<String> = []
        var day = start
        while day <= end {
            keys.insert(DayTypeCalendar.dayKey(for: day))
            guard let next = Calendar.current.date(
                byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return keys
    }

    /// This app's events on one day in one calendar: all-day,
    /// single-day, no recurrence, marker notes. The title is
    /// not part of the match, so renaming an event in the
    /// calendar app does not lose it.
    private func markedEvents(
        on dayKey: String, in calendar: EKCalendar,
        marker: String = HolidayCalendarSettings.marker
    ) -> [EKEvent] {
        guard let day = DayTypeCalendar.date(forDayKey: dayKey),
              let nextDay = Calendar.current.date(
                byAdding: .day, value: 1, to: day) else {
            return []
        }
        let predicate = store.predicateForEvents(
            withStart: day, end: nextDay, calendars: [calendar])
        return store.events(matching: predicate).filter { event in
            event.isAllDay
                && event.notes == marker
                && (event.recurrenceRules?.isEmpty ?? true)
                && Calendar.current.isDate(
                    event.startDate, inSameDayAs: day)
                && event.endDate <= nextDay
        }
    }
}

/// Destination picker shared by the 通常の日／休みの日 screen
/// and the restore screen. Calendars sharing the hint name
/// (the name written in a backup) come first and are marked.
struct HolidayCalendarPickerView: View {
    @Environment(\.dismiss) private var dismiss

    var hintName: String = ""
    var selectedID: String = ""
    var allowsUnselected: Bool = true
    var onSelect: (HolidayCalendarChoice?) -> Void

    @State private var choices: [HolidayCalendarChoice] = []

    var body: some View {
        NavigationStack {
            List {
                if allowsUnselected {
                    Button {
                        onSelect(nil)
                        dismiss()
                    } label: {
                        HStack {
                            Text("未選択（カレンダーへ入れない）")
                                .foregroundStyle(.primary)
                            Spacer()
                            if selectedID.isEmpty {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                }
                if choices.isEmpty {
                    Text("書き込めるカレンダーがありません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(choices) { choice in
                    Button {
                        onSelect(choice)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(Color(cgColor: choice.calendar.cgColor))
                                .frame(width: 12, height: 12)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(choice.title)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(choice.sourceTitle)
                                    if !hintName.isEmpty,
                                       choice.title == hintName {
                                        Text("バックアップと同じ名前")
                                            .foregroundStyle(.tint)
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if choice.id == selectedID {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                }
            }
            .navigationTitle("登録先カレンダー")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
            }
            .onAppear {
                choices = HolidayCalendarService.shared
                    .writableChoices(hintName: hintName)
            }
        }
    }
}

/// The explanation shown after calendar access was refused,
/// with a way into the system settings. Shared by every
/// entrance that asks for a destination.
struct HolidayCalendarPermissionAlert: ViewModifier {
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.alert("カレンダーへの許可がありません",
                      isPresented: $isPresented) {
            Button("設定を開く") {
                if let url = URL(
                    string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("閉じる", role: .cancel) {}
        } message: {
            Text("休みの日を選んだカレンダーへ登録し、あとから変更・削除するには、カレンダーへのフルアクセスが必要です。iPhoneの設定で、このアプリのカレンダーを「フルアクセス」にしてください。")
        }
    }
}

extension View {
    func holidayCalendarPermissionAlert(
        isPresented: Binding<Bool>
    ) -> some View {
        modifier(HolidayCalendarPermissionAlert(
            isPresented: isPresented))
    }
}
