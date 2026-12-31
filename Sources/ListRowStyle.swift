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
/// caller state only and is never saved. Rows that sit
/// beside a sibling field pass a label so the two fields
/// stay tellable apart after text replaces the
/// placeholder; the domain field also asks for the URL
/// keyboard.
struct ListSearchFieldRow: View {
    let placeholder: String
    @Binding var query: String
    var label: String? = nil
    var usesURLKeyboard = false

    var body: some View {
        HStack(spacing: 6) {
            if let label {
                Text(label)
                    .fixedSize()
            }
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(usesURLKeyboard ? .URL : .default)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label.map {
                    "\($0)の検索を消す"
                } ?? "検索を消す")
            }
        }
    }
}

/// Name and domain filter shared by the site settings
/// list and the archive list. Both fields are partial
/// matches ignoring case, and a site must satisfy both
/// when both are entered. The domain looks at the host
/// part only, never the path. Caller state only; never
/// saved.
struct SiteNameDomainFilter {
    var name = ""
    var domain = ""

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedDomain: String {
        domain.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isActive: Bool {
        !trimmedName.isEmpty || !trimmedDomain.isEmpty
    }

    /// What the closed disclosure row shows beside
    /// 「絞り込み中」, e.g. 「ドメイン syosetu.com」.
    var summaryText: String? {
        var parts: [String] = []
        if !trimmedName.isEmpty {
            parts.append("名前 \(trimmedName)")
        }
        if !trimmedDomain.isEmpty {
            parts.append("ドメイン \(trimmedDomain)")
        }
        return parts.isEmpty
            ? nil : parts.joined(separator: "・")
    }

    func matches(title: String, urlString: String) -> Bool {
        (trimmedName.isEmpty ||
         title.localizedStandardContains(trimmedName)) &&
        (trimmedDomain.isEmpty ||
         Self.hostPart(of: urlString)
            .localizedStandardContains(trimmedDomain))
    }

    /// The host part of a registered address. LinkItem.host
    /// falls back to the whole urlString when no host can
    /// be taken from it, so it cannot be used here: a
    /// domain query would then match the path of such an
    /// address. When URL gives no host (for example a
    /// schemeless "example.com/path"), take the authority
    /// part by hand instead: everything before the first
    /// "/", "?" or "#", without user info or port.
    static func hostPart(of urlString: String) -> String {
        if let host = URL(string: urlString)?.host,
           !host.isEmpty {
            return host
        }
        var rest = urlString.trimmingCharacters(
            in: .whitespacesAndNewlines)
        if let schemeEnd = rest.range(of: "://") {
            rest = String(rest[schemeEnd.upperBound...])
        } else if rest.hasPrefix("//") {
            rest = String(rest.dropFirst(2))
        }
        var authority = String(rest.prefix { character in
            character != "/" && character != "?"
                && character != "#"
        })
        if let atSign = authority.lastIndex(of: "@") {
            authority = String(
                authority[authority.index(after: atSign)...])
        }
        if authority.hasPrefix("["),
           let closing = authority.firstIndex(of: "]") {
            return String(authority[...closing])
        }
        if let colon = authority.firstIndex(of: ":") {
            authority = String(authority[..<colon])
        }
        return authority
    }
}

/// The closed-by-default 「絞り込み」 row shared by the
/// site settings list and the archive list. Inside are
/// only the name and domain fields, plus, while either
/// holds text, one operation clearing both together.
/// Tag and timing stay on their existing header icons.
/// While closed with text left in a field, the row reads
/// 「絞り込み中」 with the entered content, so a narrowed
/// list never looks unfiltered.
struct SiteNameDomainFilterDisclosure: View {
    @Binding var filter: SiteNameDomainFilter
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            ListSearchFieldRow(placeholder: "名前で検索",
                               query: $filter.name,
                               label: "名前")
            ListSearchFieldRow(placeholder: "ドメインで検索",
                               query: $filter.domain,
                               label: "ドメイン",
                               usesURLKeyboard: true)
            if filter.isActive {
                Button {
                    filter = SiteNameDomainFilter()
                } label: {
                    Label("名前とドメインをまとめて消す",
                          systemImage: "xmark.circle")
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(!isExpanded && filter.isActive
                     ? "絞り込み中" : "絞り込み")
                    .fixedSize()
                if !isExpanded, let summary = filter.summaryText {
                    Spacer(minLength: 8)
                    Text(summary)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }
}

/// Tag filter judgement shared by the site settings list
/// and the archive list: nil shows every tag, "" shows
/// tagless sites only, anything else is the one tag to
/// show. The picker menus themselves stay at each screen,
/// where their icons and placement differ.
enum SiteTagFilter {
    static func matches(tagNames: [String],
                        selectedTag: String?) -> Bool {
        guard let selectedTag else { return true }
        return selectedTag.isEmpty
            ? tagNames.isEmpty
            : tagNames.contains(selectedTag)
    }
}
