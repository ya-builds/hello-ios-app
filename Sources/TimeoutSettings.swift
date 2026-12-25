import Foundation
import SwiftUI

/// Which caller an update runs for. The update itself is one
/// shared component; only these parameters differ between the
/// screen (画面) and a background Shortcut (バッチ).
enum UpdateMode: String, Codable {
    case screen
    case batch
}

/// Timeout / parallelism parameters for one update mode, in
/// seconds (parallel is a count). Every value is user-editable
/// in 設定→動作→基本動作→タイムアウト.
struct UpdateParameters: Codable, Equatable {
    var updateCheckSeconds: Int
    var nextEpisodeSeconds: Int
    var prefetchSeconds: Int
    var parallelCount: Int
    var overallSeconds: Int
    var domainLeaseSeconds: Int
    var weatherSeconds: Int

    static let screenDefaults = UpdateParameters(
        updateCheckSeconds: 10, nextEpisodeSeconds: 15,
        prefetchSeconds: 20, parallelCount: 4,
        overallSeconds: 600, domainLeaseSeconds: 30,
        weatherSeconds: 15)
    static let batchDefaults = UpdateParameters(
        updateCheckSeconds: 12, nextEpisodeSeconds: 15,
        prefetchSeconds: 20, parallelCount: 4,
        overallSeconds: 24, domainLeaseSeconds: 30,
        weatherSeconds: 15)

    var normalized: UpdateParameters {
        UpdateParameters(
            updateCheckSeconds: Self.clamp(updateCheckSeconds),
            nextEpisodeSeconds: Self.clamp(nextEpisodeSeconds),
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

/// Storage for the timeout table. One place reads and writes it,
/// so the screen update, the batch update, prefetch, the domain
/// gate and the weather fetch all see the same values.
enum TimeoutSettingsStore {
    private static let key = "pocketLink.timeoutSettings.v1"

    static func load() -> TimeoutSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(
                TimeoutSettings.self, from: data)
        else { return TimeoutSettings() }
        return decoded.normalized
    }

    static func save(_ settings: TimeoutSettings) {
        if let data = try? JSONEncoder().encode(settings.normalized) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func reset() {
        save(TimeoutSettings())
    }

    static func parameters(for mode: UpdateMode) -> UpdateParameters {
        load().parameters(for: mode)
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
        var unit: String
    }

    private let secondChoices = [5, 10, 12, 15, 20, 24, 30, 45, 60, 90, 120, 300, 600, 900, 1800, 3600]
    private var rows: [Row] {
        [
            Row(id: "update", label: "更新確認",
                keyPath: \.updateCheckSeconds,
                choices: secondChoices, unit: "秒"),
            Row(id: "next", label: "次話確認",
                keyPath: \.nextEpisodeSeconds,
                choices: secondChoices, unit: "秒"),
            Row(id: "prefetch", label: "先取り",
                keyPath: \.prefetchSeconds,
                choices: secondChoices, unit: "秒"),
            Row(id: "parallel", label: "並列数",
                keyPath: \.parallelCount,
                choices: [1, 2, 3, 4, 6, 8, 12, 20], unit: ""),
            Row(id: "overall", label: "更新全体の制限",
                keyPath: \.overallSeconds,
                choices: secondChoices, unit: "秒"),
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
                    Text("更新は同じ処理で、画面とバッチでこの値だけが変わります。制限時間を過ぎた取得は失敗として捨て、次回の更新で再試行します。ドメイン枠の期限を過ぎた取得結果も保存しません。")
                }
                Section {
                    Button("初期値に戻す", role: .destructive) {
                        settings = TimeoutSettings()
                        TimeoutSettingsStore.save(settings)
                    }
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
        // one of the standard choices (restored backup).
        var choices = row.choices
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
