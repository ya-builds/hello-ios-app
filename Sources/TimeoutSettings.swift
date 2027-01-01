import Foundation
import SwiftUI

/// Which caller an update runs for. The update itself is one
/// shared component; only these parameters differ between the
/// screen (画面) and a background Shortcut (バッチ).
enum UpdateMode: String, Codable {
    case screen
    case batch
}

/// The one place that combines a per-process timeout with
/// the whole update's deadline. The deadline always wins:
/// a process that starts near the end of a background run
/// gets only the time left, and no new load starts once
/// the deadline has passed.
enum UpdateDeadline {
    static func timeout(
        configured: TimeInterval, deadline: Date?
    ) -> TimeInterval? {
        guard configured > 0 else { return nil }
        guard let deadline else { return configured }
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { return nil }
        return min(configured, remaining)
    }
}

/// Timeout / parallelism parameters for one update mode, in
/// seconds (parallel is a count). Every value is user-editable
/// in 設定→動作→基本動作→タイムアウト.
struct UpdateParameters: Codable, Equatable {
    var updateCheckSeconds: Int
    var prefetchSeconds: Int
    var parallelCount: Int
    var overallSeconds: Int
    var domainLeaseSeconds: Int
    var weatherSeconds: Int

    static let screenDefaults = UpdateParameters(
        updateCheckSeconds: 10,
        prefetchSeconds: 20, parallelCount: 4,
        overallSeconds: 600, domainLeaseSeconds: 30,
        weatherSeconds: 15)
    static let batchDefaults = UpdateParameters(
        updateCheckSeconds: 12,
        prefetchSeconds: 20, parallelCount: 4,
        overallSeconds: 20, domainLeaseSeconds: 30,
        weatherSeconds: 15)

    var normalized: UpdateParameters {
        UpdateParameters(
            updateCheckSeconds: Self.clamp(updateCheckSeconds),
            prefetchSeconds: Self.clamp(prefetchSeconds),
            parallelCount: min(20, max(1, parallelCount)),
            overallSeconds: Self.clamp(overallSeconds),
            domainLeaseSeconds: Self.clamp(domainLeaseSeconds),
            weatherSeconds: Self.clamp(weatherSeconds))
    }

    private static func clamp(_ seconds: Int) -> Int {
        min(3600, max(1, seconds))
    }
}

// In an extension so the memberwise initializer stays available;
// `encode(to:)` remains synthesized.
extension UpdateParameters {
    /// Tolerant decoding: a missing or mistyped field falls back
    /// to that field's initial value only. Standalone decoding
    /// uses the screen defaults; `TimeoutSettings` decodes its
    /// screen and batch values with each mode's own defaults.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        enum CodingKeys: String, CodingKey {
            case updateCheckSeconds
            case prefetchSeconds, parallelCount, overallSeconds
            case domainLeaseSeconds, weatherSeconds
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = UpdateParameters.screenDefaults
        updateCheckSeconds = container.tolerant(
            Int.self, forKey: .updateCheckSeconds,
            default: defaults.updateCheckSeconds,
            label: "タイムアウトの更新確認")
        prefetchSeconds = container.tolerant(
            Int.self, forKey: .prefetchSeconds,
            default: defaults.prefetchSeconds,
            label: "タイムアウトの先取り")
        parallelCount = container.tolerant(
            Int.self, forKey: .parallelCount,
            default: defaults.parallelCount,
            label: "タイムアウトの並列数")
        overallSeconds = container.tolerant(
            Int.self, forKey: .overallSeconds,
            default: defaults.overallSeconds,
            label: "タイムアウトの更新全体の制限")
        domainLeaseSeconds = container.tolerant(
            Int.self, forKey: .domainLeaseSeconds,
            default: defaults.domainLeaseSeconds,
            label: "タイムアウトのドメイン枠の期限")
        weatherSeconds = container.tolerant(
            Int.self, forKey: .weatherSeconds,
            default: defaults.weatherSeconds,
            label: "タイムアウトの天気の取得")
    }
}

/// Screen and batch parameters side by side, as shown in the
/// settings table.
struct TimeoutSettings: Codable, Equatable {
    var screen: UpdateParameters = .screenDefaults
    var batch: UpdateParameters = .batchDefaults

    var normalized: TimeoutSettings {
        TimeoutSettings(screen: screen.normalized, batch: batch.normalized)
    }

    func parameters(for mode: UpdateMode) -> UpdateParameters {
        (mode == .screen ? screen : batch).normalized
    }
}

// In an extension so the memberwise initializer stays available;
// `encode(to:)` remains synthesized.
extension TimeoutSettings {
    /// Tolerant decoding: a missing or mistyped field falls back
    /// to that field's initial value only, using each mode's own
    /// defaults (the screen and batch values differ), so a
    /// partly broken batch object does not inherit screen
    /// values. A missing, null or non-object mode value falls
    /// back to that mode's whole defaults.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        enum CodingKeys: String, CodingKey {
            case screen, batch
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)

        func parameters(
            forKey key: CodingKeys,
            defaults: UpdateParameters,
            label: String
        ) -> UpdateParameters {
            enum ParameterKeys: String, CodingKey {
                case updateCheckSeconds
                case prefetchSeconds, parallelCount, overallSeconds
                case domainLeaseSeconds, weatherSeconds
            }
            guard container.contains(key),
                  (try? container.decodeNil(forKey: key)) != true,
                  let nested = try? container.nestedContainer(
                      keyedBy: ParameterKeys.self, forKey: key)
            else {
                // Missing records as missing; null / non-object
                // records as unreadable. Either way the whole
                // mode falls back to its defaults.
                return container.tolerant(
                    UpdateParameters.self, forKey: key,
                    default: defaults, label: label)
            }
            return UpdateParameters(
                updateCheckSeconds: nested.tolerant(
                    Int.self, forKey: .updateCheckSeconds,
                    default: defaults.updateCheckSeconds,
                    label: "\(label)の更新確認"),
                prefetchSeconds: nested.tolerant(
                    Int.self, forKey: .prefetchSeconds,
                    default: defaults.prefetchSeconds,
                    label: "\(label)の先取り"),
                parallelCount: nested.tolerant(
                    Int.self, forKey: .parallelCount,
                    default: defaults.parallelCount,
                    label: "\(label)の並列数"),
                overallSeconds: nested.tolerant(
                    Int.self, forKey: .overallSeconds,
                    default: defaults.overallSeconds,
                    label: "\(label)の更新全体の制限"),
                domainLeaseSeconds: nested.tolerant(
                    Int.self, forKey: .domainLeaseSeconds,
                    default: defaults.domainLeaseSeconds,
                    label: "\(label)のドメイン枠の期限"),
                weatherSeconds: nested.tolerant(
                    Int.self, forKey: .weatherSeconds,
                    default: defaults.weatherSeconds,
                    label: "\(label)の天気の取得"))
        }

        screen = parameters(
            forKey: .screen, defaults: .screenDefaults,
            label: "タイムアウト（画面）")
        batch = parameters(
            forKey: .batch, defaults: .batchDefaults,
            label: "タイムアウト（バッチ）")
    }
}

/// Storage for the timeout table. One place reads and writes it,
/// so the screen update, the batch update, prefetch, the domain
/// gate and the weather fetch all see the same values.
enum TimeoutSettingsStore {
    private static var key: String {
        AppSettings.key(.timeoutSettings)
    }

    static func load() -> TimeoutSettings {
        StoredJSON.load(
            TimeoutSettings.self, key: key,
            defaults: .standard)?.normalized ?? TimeoutSettings()
    }

    static func save(_ settings: TimeoutSettings) {
        StoredJSON.save(
            settings.normalized, key: key, defaults: .standard)
    }

    static func reset() {
        save(TimeoutSettings())
        // The per-domain page processing times are
        // derived measurements, not settings: they
        // are not in the backup, and resetting the
        // timeout settings clears them with it.
        PageProcessingTimeStore.reset()
    }

    static func parameters(for mode: UpdateMode) -> UpdateParameters {
        load().parameters(for: mode)
    }
}

/// The previous page processing time per domain,
/// shared by the screen and the batch: one value
/// per host, updated only by a page that finished
/// normally before the whole update's deadline.
/// A page cut off by the deadline never updates
/// it, so one hung wait cannot make its domain
/// unstartable forever. The next page starts only
/// when the time left to the deadline covers the
/// previous measured time; a domain with no
/// measurement starts its first page. Derived
/// measurements only: never in the backup, and
/// cleared when the timeout settings reset.
enum PageProcessingTimeStore {
    private static let key =
        "pocketLink.pageProcessingTimes.v1"
    private static let lock = NSLock()

    private static func normalizedHost(
        _ host: String?
    ) -> String? {
        guard let host, !host.isEmpty else { return nil }
        return host.lowercased()
    }

    static func previousSeconds(
        host: String?
    ) -> TimeInterval? {
        guard let host = normalizedHost(host)
        else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let values = StoredJSON.load(
            [String: Double].self, key: key,
            defaults: .standard) ?? [:]
        guard let seconds = values[host],
              seconds > 0, seconds.isFinite
        else { return nil }
        return seconds
    }

    /// Whether the next page of this domain may
    /// start: the time left to the whole update's
    /// deadline covers the previous measured page
    /// time. No measurement (or no deadline, an
    /// entrance the overall limit does not govern)
    /// starts, as before.
    static func canStart(
        host: String?, deadline: Date?,
        now: Date = Date()
    ) -> Bool {
        guard let deadline else { return true }
        let remaining = deadline.timeIntervalSince(now)
        guard remaining > 0 else { return false }
        guard let previous = previousSeconds(host: host)
        else { return true }
        return remaining >= previous
    }

    static func record(
        host: String?, seconds: TimeInterval,
        deadline: Date?
    ) {
        guard let host = normalizedHost(host),
              seconds > 0, seconds.isFinite,
              deadline.map({ Date() < $0 }) ?? true
        else { return }
        lock.lock()
        defer { lock.unlock() }
        var values = StoredJSON.load(
            [String: Double].self, key: key,
            defaults: .standard) ?? [:]
        values[host] = seconds
        StoredJSON.save(values, key: key, defaults: .standard)
    }

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// 設定→動作→基本動作の一番下「タイムアウト」: the table of
/// 項目 × 画面の設定値 / バッチの設定値. Each cell is a picker
/// of second counts (parallel is a count), so no free-form
/// number entry is needed on the phone.
struct TimeoutSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var settings = TimeoutSettingsStore.load()

    private struct Row: Identifiable {
        var id: String
        var label: String
        var keyPath: WritableKeyPath<UpdateParameters, Int>
        var choices: [Int]
        /// Batch-only choices when they differ
        /// from the screen's (the batch overall
        /// limit is at most 20 seconds).
        var batchChoices: [Int]? = nil
        var unit: String
    }

    private let secondChoices = [5, 10, 12, 15, 20, 24, 30, 45, 60, 90, 120, 300, 600, 900, 1800, 3600]
    private var rows: [Row] {
        [
            Row(id: "update", label: "更新確認",
                keyPath: \.updateCheckSeconds,
                choices: secondChoices, unit: "秒"),
            Row(id: "prefetch", label: "先取り",
                keyPath: \.prefetchSeconds,
                choices: secondChoices, unit: "秒"),
            Row(id: "parallel", label: "並列数",
                keyPath: \.parallelCount,
                choices: [1, 2, 3, 4, 6, 8, 12, 20], unit: ""),
            Row(id: "overall", label: "更新全体の制限",
                keyPath: \.overallSeconds,
                choices: secondChoices,
                batchChoices: secondChoices.filter { $0 <= 20 },
                unit: "秒"),
            Row(id: "lease", label: "ドメイン枠の期限",
                keyPath: \.domainLeaseSeconds,
                choices: secondChoices, unit: "秒"),
            Row(id: "weather", label: "天気の取得",
                keyPath: \.weatherSeconds,
                choices: secondChoices, unit: "秒"),
        ]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("項目")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("画面の設定値")
                            .frame(width: 92, alignment: .trailing)
                        Text("バッチの設定値")
                            .frame(width: 104, alignment: .trailing)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    ForEach(rows) { row in
                        HStack {
                            Text(row.label)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            valuePicker(row, mode: .screen)
                                .frame(width: 92, alignment: .trailing)
                            valuePicker(row, mode: .batch)
                                .frame(width: 104, alignment: .trailing)
                        }
                    }
                } footer: {
                    SettingsExplanationView("制限時間：画面とバッチで値だけ変えられます。更新は同じ処理で、画面とバッチでこの値だけが変わります。制限時間を過ぎた取得は失敗として捨て、次回の更新で再試行します。ドメイン枠の期限を過ぎた取得結果も保存しません。バッチの更新全体の制限は20秒以下だけ選べます。")
                }
                Section {
                    Button("初期値に戻す", role: .destructive) {
                        settings = TimeoutSettings()
                        TimeoutSettingsStore.save(settings)
                        PageProcessingTimeStore.reset()
                    }
                }
            }
            .onAppear {
                // A stored batch overall limit over
                // 20 seconds (the old initial value,
                // a restored backup) is set back to
                // 20 when this screen is shown, and
                // saved; until then the stored value
                // stands, as decided.
                if settings.batch.overallSeconds > 20 {
                    settings.batch.overallSeconds = 20
                    TimeoutSettingsStore.save(settings)
                }
            }
            .navigationTitle("タイムアウト")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                }
            }
        }
    }

    private func valuePicker(_ row: Row, mode: UpdateMode) -> some View {
        let binding = Binding<Int>(
            get: {
                mode == .screen
                    ? settings.screen[keyPath: row.keyPath]
                    : settings.batch[keyPath: row.keyPath]
            },
            set: { value in
                if mode == .screen {
                    settings.screen[keyPath: row.keyPath] = value
                } else {
                    settings.batch[keyPath: row.keyPath] = value
                }
                TimeoutSettingsStore.save(settings)
            })
        // Keep the current value selectable even when it is not
        // one of the standard choices (restored backup). The
        // batch overall limit is clamped to 20 on display
        // below, so no larger value is offered there.
        var choices = mode == .batch
            ? (row.batchChoices ?? row.choices)
            : row.choices
        if !choices.contains(binding.wrappedValue) {
            choices.append(binding.wrappedValue)
            choices.sort()
        }
        return Picker("", selection: binding) {
            ForEach(choices, id: \.self) { value in
                Text("\(value)\(row.unit)").tag(value)
            }
        }
        .labelsHidden()
        .tint(.primary)
    }
}
