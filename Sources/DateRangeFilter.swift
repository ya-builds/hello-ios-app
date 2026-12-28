import SwiftUI

/// Inclusive day range shared by the past-task list and the
/// Pomodoro record list. The two pickers may be in either
/// order (the past list starts with the newer day first);
/// the range itself is always oldest...newest.
struct DateRangeFilter {
    var first: Date
    var second: Date

    var range: ClosedRange<Date> {
        let a = Calendar.current.startOfDay(for: first)
        let b = Calendar.current.startOfDay(for: second)
        return min(a, b)...max(a, b)
    }

    func contains(day: Date) -> Bool {
        range.contains(Calendar.current.startOfDay(for: day))
    }

    /// The seven days ending on `day`, inclusive.
    static func lastSevenDays(endingOn day: Date) -> DateRangeFilter {
        let end = Calendar.current.startOfDay(for: day)
        let start = Calendar.current.date(
            byAdding: .day, value: -6, to: end) ?? end
        return DateRangeFilter(first: start, second: end)
    }
}

/// Compact one-row date-range pickers, shared by the
/// past-task list and the Pomodoro record list. Extra
/// controls (the past list's 詳細条件 button) sit at the
/// trailing edge of the same row.
struct DateRangeFilterRow<Trailing: View>: View {
    @Binding var first: Date
    @Binding var second: Date
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 4) {
            DatePicker("", selection: $first,
                       displayedComponents: .date)
                .labelsHidden()
            Text("〜").foregroundStyle(.secondary)
            DatePicker("", selection: $second,
                       displayedComponents: .date)
                .labelsHidden()
            Spacer(minLength: 0)
            trailing()
        }
    }
}

extension DateRangeFilterRow where Trailing == EmptyView {
    init(first: Binding<Date>, second: Binding<Date>) {
        self.init(first: first, second: second) { EmptyView() }
    }
}
