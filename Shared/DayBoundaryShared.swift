import Foundation

/// The one logical-day judgement, shared by the app, the
/// widget and the Watch surfaces. The day-boundary setting
/// (日替わり時刻) only decides which logical day an actual
/// date/time belongs to; entered dates and times are never
/// moved. Unfinished items are reclassified under the
/// current boundary, while a finished item keeps the logical
/// day fixed at its operation time
/// (`operationLogicalDay(at:)`), so changing the boundary
/// later never moves a record day.
///
/// `current` / the static wrappers read the app's own
/// defaults and are for the app process only; extensions
/// pass the boundary minutes they were given (for example
/// from the widget snapshot) explicitly.

// MARK: - Day boundary

/// The logical day used by tasks. A logical day starts at
/// `dayBoundaryMinutes` after midnight instead of at 0:00, so with a
/// boundary of 4:00, 2026-12-23 02:00 still belongs to the logical day
/// whose calendar date is 2026-12-22.
///
/// A scheduled day (`scheduledDay`) is always stored as the calendar date
/// of the logical day, normalised with `Calendar.startOfDay`.
struct DayBoundary: Equatable {
    /// Storage key and initial value are defined once in
    /// AppSettings (日替わり時刻).
    static var defaultsKey: String {
        AppSettings.key(.dayBoundaryMinutes)
    }

    /// Minutes after midnight at which the logical day rolls over (0...1439).
    let minutes: Int

    /// With no argument, reads the stored boundary (default 0).
    init(minutes: Int? = nil) {
        let value = minutes ?? UserDefaults.standard.integer(forKey: Self.defaultsKey)
        self.minutes = Self.normalised(value)
    }

    static func normalised(_ value: Int) -> Int {
        ((value % 1440) + 1440) % 1440
    }

    static var currentMinutes: Int {
        normalised(UserDefaults.standard.integer(forKey: defaultsKey))
    }

    static var current: DayBoundary { DayBoundary(minutes: currentMinutes) }

    /// Calendar date (start of day) of the logical day containing `date`.
    func logicalDate(for date: Date) -> Date {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let minuteOfDay = calendar.component(.hour, from: date) * 60
            + calendar.component(.minute, from: date)
        if minuteOfDay < minutes {
            return calendar.date(byAdding: .day, value: -1, to: start) ?? start
        }
        return start
    }

    /// Same as `logicalDate(for:)`.
    func logicalDay(for date: Date) -> Date { logicalDate(for: date) }

    /// Weekday of the logical day containing `date` (1 = Sunday ... 7 = Saturday).
    func weekday(for date: Date) -> Int {
        Calendar.current.component(.weekday, from: logicalDate(for: date))
    }

    /// The real moment a logical day begins.
    func actualStart(ofLogicalDay scheduledDay: Date) -> Date {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: scheduledDay)
        return calendar.date(byAdding: .minute, value: minutes, to: start) ?? start
    }

    func isSameLogicalDay(_ lhs: Date, _ rhs: Date) -> Bool {
        logicalDate(for: lhs) == logicalDate(for: rhs)
    }

    /// The logical day an operation at `date` belongs to,
    /// under the boundary in effect at that moment. Finished
    /// items store this value, so a later boundary change
    /// reclassifies unfinished items only.
    func operationLogicalDay(at date: Date) -> Date {
        logicalDate(for: date)
    }

    /// Real moment the next logical day begins after `date`.
    func nextBoundary(after date: Date) -> Date {
        let calendar = Calendar.current
        let nextLogicalDay = calendar.date(
            byAdding: .day, value: 1, to: logicalDate(for: date))
            ?? logicalDate(for: date)
        return actualStart(ofLogicalDay: nextLogicalDay)
    }

    /// The real moment notifications for a scheduled day begin.
    /// A time before the day boundary falls inside the logical day only on
    /// the next calendar day (e.g. boundary 4:00, time 2:00 -> next day 2:00).
    /// The logical day an actual calendar date plus start time
    /// belongs to. A one-off task, a manually created
    /// occurrence and 「今回分を編集」 take their date and start
    /// time as an actual date and time: with a 4:00 boundary,
    /// 12/27 3:00 is the 12/26 logical day, so it belongs to
    /// the normal list on 12/26, not the future list. Without
    /// a start time the calendar date is the logical day.
    func logicalDay(calendarDay: Date, hasStartTime: Bool,
                    hour: Int, minute: Int) -> Date {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: calendarDay)
        guard hasStartTime, hour * 60 + minute < minutes else {
            return day
        }
        return calendar.date(byAdding: .day, value: -1, to: day) ?? day
    }

    /// The actual calendar date a logical day plus start time
    /// falls on, the inverse of `logicalDay(calendarDay:...)`:
    /// editors and rows show this date with the start time, so
    /// reopening and saving again never shifts the day.
    func calendarDay(logicalDay: Date, hasStartTime: Bool,
                     hour: Int, minute: Int) -> Date {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: logicalDay)
        guard hasStartTime, hour * 60 + minute < minutes else {
            return day
        }
        return calendar.date(byAdding: .day, value: 1, to: day) ?? day
    }

    func notificationStart(scheduledDay: Date, hour: Int, minute: Int) -> Date {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: scheduledDay)
        if hour * 60 + minute < minutes {
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
    }

    // Convenience wrappers using the stored boundary.
    static func logicalDate(for date: Date) -> Date { current.logicalDate(for: date) }
    static func operationLogicalDay(at date: Date) -> Date {
        current.operationLogicalDay(at: date)
    }
    static func logicalDay(for date: Date) -> Date { current.logicalDay(for: date) }
    static func weekday(for date: Date) -> Int { current.weekday(for: date) }
    static func actualStart(ofLogicalDay scheduledDay: Date) -> Date {
        current.actualStart(ofLogicalDay: scheduledDay)
    }
    static func isSameLogicalDay(_ lhs: Date, _ rhs: Date) -> Bool {
        current.isSameLogicalDay(lhs, rhs)
    }
    static func notificationStart(scheduledDay: Date, hour: Int, minute: Int) -> Date {
        current.notificationStart(scheduledDay: scheduledDay, hour: hour, minute: minute)
    }
}
