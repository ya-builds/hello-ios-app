import SwiftUI

/// The gray divider bar shared by the task lists and the
/// Pomodoro record list: title on the left, count on the
/// right. Appearance only; each list keeps its own content.
struct ListSectionHeaderView: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            Text("\(count)件")
                .font(.caption)
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gray)
        .listRowInsets(EdgeInsets())
        .textCase(nil)
    }
}

/// Title for a day divider bar, e.g. 「1月1日（金）」 this
/// year and 「2027年1月1日（金）」 otherwise. The day is the
/// actual calendar day the caller grouped by; no day-boundary
/// adjustment happens here.
enum ListDayTitle {
    static func text(for day: Date) -> String {
        let calendar = Calendar.current
        let parts = calendar.dateComponents(
            [.year, .month, .day, .weekday], from: day)
        let weekdays = ["日", "月", "火", "水", "木", "金", "土"]
        let weekday = weekdays[
            min(max((parts.weekday ?? 1) - 1, 0), weekdays.count - 1)]
        let monthDay = "\(parts.month ?? 1)月\(parts.day ?? 1)日（\(weekday)）"
        let currentYear = calendar.component(.year, from: Date())
        return parts.year == currentYear
            ? monthDay : "\(parts.year ?? currentYear)年\(monthDay)"
    }
}

/// Shared compact row: no left icon, so the name gets the
/// full width (up to two lines) over a one-line subtitle.
/// Preview rows are tinted so a scheduled repeat reads
/// differently from a real task. Rows with nowhere to
/// navigate to (Pomodoro records) pass showsChevron false
/// so the row does not look tappable.
struct ListRowContentView: View {
    let text: String
    let subtitle: String
    let isPreview: Bool
    var showsChevron: Bool = true

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isPreview ? Color.teal : Color.primary)
                    .lineLimit(2)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(isPreview
                            ? Color.teal.opacity(0.75) : Color.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 1)
    }
}

/// Search field row shared by the past list's detail
/// conditions and the template list: magnifier, field, and
/// a clear button while text is present. The query is
/// caller state only and is never saved.
struct ListSearchFieldRow: View {
    let placeholder: String
    @Binding var query: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("検索を消す")
            }
        }
    }
}
