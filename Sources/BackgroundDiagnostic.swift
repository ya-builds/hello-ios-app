import Foundation
import UIKit

/// On-device diagnostic log for background (Shortcut) entrances,
/// shown in Settings -> Data -> 診断 next to the page and
/// Pomodoro diagnostics. It exists so a night-time automation
/// failure leaves a trace: which entrance ran, which stage it
/// reached, and why a stage was skipped or failed.
///
/// The overall 「診断を記録する」 switch stops this log
/// too; with it on, the existing 「裏処理の診断を記録する」
/// switch decides this log alone. The overall switch wins.
///
/// Lines carry only the date/time, entrance name, stage name,
/// result, elapsed time, a reason code, counts, the app state
/// and whether protected data was readable. Site names, titles,
/// tag names, host names, folder names, file paths and URLs are
/// never recorded.
///
/// A Shortcut action cannot tell whether it was run by hand or
/// by an automation: App Intents receive no invocation-source
/// information. The log therefore records the facts that let a
/// person judge afterwards (time, app state, protected-data
/// state) and marks the trigger as indistinguishable instead of
/// guessing.
///
/// The lines themselves are not part of settings reset.
/// They travel in a backup only when overall recording,
/// background recording and
/// the user left "診断記録をバックアップに含める" on
/// (its default); restoring merges them with the lines
/// already on the device instead of replacing them.
enum BackgroundDiagnostic {
    private static let key = "pocketLink.backgroundDiagnostic.v1"

    /// The recording switch (default on, for new and
    /// existing installs alike). Turning it off stops new
    /// lines; lines already recorded stay until the user
    /// clears the diagnostics.
    static var isRecordingEnabled: Bool {
        DiagnosticRecordingStore.isEnabled
            && AppSettings.bool(.backgroundDiagnosticEnabled)
    }

    /// Whether recorded lines travel in a backup (default
    /// on). Meaningful only while overall and background
    /// recording are both on; the settings screen shows
    /// the switch only then, and `backupLines` judges the
    /// same way.
    static var isIncludedInBackup: Bool {
        AppSettings.bool(.backgroundDiagnosticIncludeInBackup)
    }

    /// Lines to write into a backup, or nil when they must
    /// not travel (overall or background recording off, or
    /// inclusion off). An
    /// empty array means inclusion is on but nothing has
    /// been recorded yet, which restore tells apart from
    /// a backup that never carried the lines.
    static var backupLines: [String]? {
        guard isRecordingEnabled, isIncludedInBackup else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        return storedLinesLocked()
    }

    /// Merge lines restored from a backup with the lines
    /// already on this device. Nothing already recorded is
    /// deleted: identical lines are de-duplicated, the
    /// merged log is ordered by its timestamp prefix, and
    /// only the newest `maxLines` are kept, the same cap
    /// recording itself applies.
    static func mergeRestoredLines(_ restored: [String]) {
        guard !restored.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var seen = Set<String>()
        var merged: [String] = []
        for line in storedLinesLocked() + restored
        where !line.isEmpty && seen.insert(line).inserted {
            merged.append(line)
        }
        merged.sort()
        if merged.count > maxLines {
            merged.removeFirst(merged.count - maxLines)
        }
        UserDefaults.standard.set(
            merged.joined(separator: "\n"), forKey: key)
    }

    private static func storedLinesLocked() -> [String] {
        (UserDefaults.standard.string(forKey: key) ?? "")
            .split(separator: "\n").map(String.init)
    }
    private static let maxLines =
        DiagnosticLogLimit.maxLines
    private static let lock = NSLock()

    static var text: String {
        lock.lock()
        defer { lock.unlock() }
        let stored = UserDefaults.standard.string(forKey: key)
        return stored?.isEmpty == false ? stored! : "まだありません。"
    }

    /// Manual clear from Settings -> Data. Only the
    /// diagnostic log itself is removed.
    static func clear() {
        lock.lock()
        defer { lock.unlock() }
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// One recorded line. `counts` is a short pre-formatted
    /// summary such as "対象=3 成功=2 失敗=1"; callers must not
    /// put names or URLs in it.
    static func record(
        entrance: String,
        stage: String,
        result: String,
        elapsed: TimeInterval? = nil,
        reason: String? = nil,
        counts: String? = nil
    ) {
        guard isRecordingEnabled else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        var parts = [
            formatter.string(from: Date()),
            "入口=\(entrance)",
            "段階=\(stage)",
            "結果=\(result)"
        ]
        if let elapsed {
            parts.append(
                "経過=\(String(format: "%.1f", elapsed))秒")
        }
        if let reason, !reason.isEmpty {
            parts.append("理由=\(reason)")
        }
        if let counts, !counts.isEmpty {
            parts.append(counts)
        }
        parts.append("アプリ状態=\(appStateLabel)")
        parts.append(
            "保護データ=\(UIApplication.shared.isProtectedDataAvailable ? "読める" : "読めない")")
        parts.append("実行元=手動/自動区別不可")
        appendLine(parts.joined(separator: " "))
    }

    /// Reason code for an error: domain and code only, never
    /// the localised description (it can contain paths).
    static func reasonCode(for error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain)/\(nsError.code)"
    }

    private static var appStateLabel: String {
        switch UIApplication.shared.applicationState {
        case .active: return "前面"
        case .inactive: return "遷移中"
        case .background: return "背面"
        @unknown default: return "不明"
        }
    }

    private static func appendLine(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        var lines = storedLinesLocked()
        lines.append(line)
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
        UserDefaults.standard.set(
            lines.joined(separator: "\n"), forKey: key)
    }
}

/// Who called a shared process. Shared processes (widget
/// publishing, notification rebuild, share-sheet import,
/// pending-action applying, weather check, backup) receive
/// this from their caller so the same code serves both: a
/// screen call records nothing in the background log, a
/// background-entrance call records its stages. The process
/// itself is never duplicated for the two callers.
enum BackgroundDiagnosticCaller {
    case screen
    case backgroundEntrance
}

/// One background entrance run: records the start line on
/// creation and the finish (or skip / failure) line when the
/// caller reports it, so a run that was cut off mid-way shows
/// a start with no finish. Stage lines share the same
/// entrance name and elapsed clock. A run created for a
/// screen caller is inert: every method is a no-op, so
/// normal screen updates never grow the background log.
struct BackgroundDiagnosticRun {
    /// The background run in flight on this task, set by a
    /// background entrance around shared processes whose
    /// inner waits (cookie fetch, JavaScript evaluation,
    /// web-archive creation) are worth a start/end pair.
    /// Screen calls never set it, so the same shared code
    /// records nothing from the screen. A start line with
    /// no end line means the process stopped inside.
    @TaskLocal static var current: BackgroundDiagnosticRun?

    let entrance: String
    let caller: BackgroundDiagnosticCaller
    private let startedAt = Date()

    init(
        entrance: String,
        caller: BackgroundDiagnosticCaller = .backgroundEntrance,
        counts: String? = nil
    ) {
        self.entrance = entrance
        self.caller = caller
        guard caller == .backgroundEntrance,
              BackgroundDiagnostic.isRecordingEnabled else { return }
        BackgroundDiagnostic.record(
            entrance: entrance, stage: "開始", result: "開始",
            counts: counts)
    }

    private var isEnabled: Bool {
        caller == .backgroundEntrance
            && BackgroundDiagnostic.isRecordingEnabled
    }

    private var elapsed: TimeInterval {
        Date().timeIntervalSince(startedAt)
    }

    func stageStart(_ stageName: String, counts: String? = nil) {
        stage(stageName, result: "開始", counts: counts)
    }

    func stageEnd(
        _ stageName: String, counts: String? = nil
    ) {
        stage(stageName, result: "終了", counts: counts)
    }

    func stage(
        _ stage: String,
        result: String = "成功",
        reason: String? = nil,
        counts: String? = nil
    ) {
        guard isEnabled else { return }
        BackgroundDiagnostic.record(
            entrance: entrance, stage: stage, result: result,
            elapsed: elapsed, reason: reason, counts: counts)
    }

    func finish(counts: String? = nil, deadline: Date? = nil) {
        guard isEnabled else { return }
        // A run that was suspended past its whole-update
        // deadline and only resumed when the app came to
        // the foreground did not succeed in the background,
        // even though its remaining code ran to the end.
        let timedOut = deadline.map { Date() >= $0 } ?? false
        BackgroundDiagnostic.record(
            entrance: entrance, stage: "終了",
            result: timedOut ? "時間切れ" : "成功",
            elapsed: elapsed,
            reason: timedOut ? "全体期限超過" : nil,
            counts: counts)
    }

    func skip(stage: String, reason: String, counts: String? = nil) {
        guard isEnabled else { return }
        BackgroundDiagnostic.record(
            entrance: entrance, stage: stage, result: "見送り",
            elapsed: elapsed, reason: reason, counts: counts)
    }

    func fail(stage: String, reason: String, counts: String? = nil) {
        guard isEnabled else { return }
        BackgroundDiagnostic.record(
            entrance: entrance, stage: stage, result: "失敗",
            elapsed: elapsed, reason: reason, counts: counts)
    }
}
