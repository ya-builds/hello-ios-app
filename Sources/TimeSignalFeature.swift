import SwiftUI
import UserNotifications

/// The two rows for one announcement choice: how it
/// announces itself, and which sound it plays, with a
/// preview button for the sound. Shared by the Pomodoro
/// phase ends and the time-signal editor, so the choices,
/// labels and preview never drift apart.
struct AnnouncementSettingsRows: View {
    let title: String
    let soundTitle: String
    @Binding var alert: AnnouncementSettings
    var onModeChanged: (AnnouncementMode) -> Void = { _ in }

    var body: some View {
        Picker(title, selection: Binding(
            get: { alert.mode },
            set: { mode in
                alert.mode = mode
                onModeChanged(mode)
            })) {
            ForEach(AnnouncementMode.allCases, id: \.self) {
                Text($0.label).tag($0)
            }
        }
        .pickerStyle(.navigationLink)
        HStack(spacing: 8) {
            Picker(soundTitle, selection: $alert.sound) {
                ForEach(AnnouncementSound.allCases, id: \.self) {
                    Text($0.label).tag($0)
                }
            }
            .pickerStyle(.navigationLink)
            Button {
                PomodoroAmbientSoundPlayer.shared
                    .playAnnouncementSound(alert.sound)
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("音を試し聴きする")
        }
    }
}

/// One time signal （時報）: a clock time that announces
/// itself every matching day. Several signals may share
/// the same time (for example a normal-day 9:00 and a
/// rest-day 9:00, or different announcement kinds), so
/// identity is the ID, never the time. The announcement
/// kind and sound are the shared ones the Pomodoro phase
/// end uses, and 対象の日 is the remaining-notification
/// one, judged by the logical day through the same
/// `DayTypeCalendar`.
struct TimeSignal: Identifiable, Codable, Equatable {
    var id = UUID()
    var isEnabled = true
    var hour = 9
    var minute = 0
    var targetDay: RemainingNotificationTargetDay = .unspecified
    var announcement = AnnouncementSettings(
        mode: .notification, sound: .chime)
    /// Free-form memo shown in the list and in the
    /// notification / alarm presentation. Empty reads as
    /// 「時報」.
    var memo = ""

    var timeText: String {
        String(format: "%d:%02d", hour, minute)
    }

    var displayName: String {
        let trimmed = memo.trimmingCharacters(
            in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "時報" : trimmed
    }

    var summaryText: String {
        var parts = [timeText]
        if targetDay != .unspecified {
            parts.append(targetDay.label)
        }
        parts.append(announcement.mode.label)
        if announcement.mode != .none {
            parts.append(announcement.sound.label)
        }
        return parts.joined(separator: "・")
    }

    /// List order: by time, then by 対象の日 in the same
    /// order the notification settings show them
    /// （指定なし → 通常の日だけ → 休みの日だけ）, then by
    /// memo so equal rows stay stable.
    static func sorted(_ signals: [TimeSignal]) -> [TimeSignal] {
        signals.sorted { a, b in
            if a.hour != b.hour { return a.hour < b.hour }
            if a.minute != b.minute { return a.minute < b.minute }
            let aDay = RemainingNotificationTargetDay.allCases
                .firstIndex(of: a.targetDay) ?? 0
            let bDay = RemainingNotificationTargetDay.allCases
                .firstIndex(of: b.targetDay) ?? 0
            if aDay != bDay { return aDay < bDay }
            return a.displayName < b.displayName
        }
    }
}


// In an extension so the memberwise initializer stays
// available; `encode(to:)` remains synthesized.
extension TimeSignal {
    /// Tolerant decoding, the same shape as a remaining-
    /// notification rule: a missing or mistyped field
    /// falls back to the value a new time signal starts
    /// with, instead of dropping the whole settings or
    /// backup decode.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        enum CodingKeys: String, CodingKey {
            case id, isEnabled, hour, minute, targetDay
            case announcement, memo
        }
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        id = container.tolerant(
            UUID.self, forKey: .id,
            default: UUID(), label: "時報の識別子")
        isEnabled = container.tolerant(
            Bool.self, forKey: .isEnabled,
            default: true, label: "時報の有効状態")
        hour = container.tolerantInt(
            forKey: .hour, default: 9,
            label: "時報の時刻（時）", range: 0...23)
        minute = container.tolerantInt(
            forKey: .minute, default: 0,
            label: "時報の時刻（分）", range: 0...59)
        targetDay = container.tolerantOptional(
            RemainingNotificationTargetDay.self,
            forKey: .targetDay,
            label: "時報の対象の日") ?? .unspecified
        announcement = container.tolerant(
            AnnouncementSettings.self,
            forKey: .announcement,
            default: AnnouncementSettings(
                mode: .notification, sound: .chime),
            label: "時報の鳴らし方と音")
        memo = container.tolerant(
            String.self, forKey: .memo,
            default: "", label: "時報のメモ")
    }
}

/// Reserves time signals. Normal notifications join the
/// shared 64-request budget through `NotificationRebuilder`
/// (the caller passes the capacity left after the
/// reminders estimate and the Pomodoro phase end, and
/// remaining-item notifications then use what is left, so
/// a time signal never pushes a reminder out and the
/// total never exceeds the limit). AlarmKit alarms and
/// sound-only playback are outside that budget.
///
/// Each kind reserves ahead the same way the existing
/// notifications do, replenished on every rebuild (app
/// launch, foreground, day rollover, settings changes,
/// day-period changes, restore, reset all pass through
/// the one rebuild entrance): normal notifications take
/// the occurrences inside the same 48-hour window the
/// remaining-item scheduler prioritises, so a daily time
/// signal cannot starve the repeating remaining-item
/// chains of the whole budget; alarms, which are outside
/// the budget, reserve as far ahead as the shared limit
/// allows; sound-only arms the next occurrence of each
/// signal and re-arms after ringing. A time
/// before the day-boundary time belongs to the previous
/// logical day, exactly like a remaining-notification
/// chain: 対象の日 is judged on that logical day and the
/// ring itself is at the entered clock time.
@MainActor
enum TimeSignalScheduler {
    static let notificationIDPrefix = "timesignal."

    private static let alarmsKey =
        "pocketLink.timeSignal.alarms.v1"
    private static var generation = 0
    private static var soundWorkItems: [DispatchWorkItem] = []
    /// Context of the last rebuild, so a sound-only ring
    /// can arm the next occurrence without waiting for
    /// the next rebuild.
    private static var lastContext:
        (overrides: [DayPeriodOverride], boundaryMinutes: Int)?

    private struct Occurrence {
        var signal: TimeSignal
        var date: Date
    }

    /// Future occurrences of one kind, soonest first,
    /// capped at the shared pending limit.
    private static func occurrences(
        signals: [TimeSignal], mode: AnnouncementMode,
        overrides: [DayPeriodOverride],
        boundaryMinutes: Int, now: Date,
        horizon: TimeInterval? = nil
    ) -> [Occurrence] {
        let boundary = DayBoundary(
            minutes: boundaryMinutes)
        let logicalToday = boundary.logicalDate(for: now)
        var result: [Occurrence] = []
        for signal in signals where signal.isEnabled
            && signal.announcement.mode == mode {
            var found = 0
            // The remaining-notification scheduler also
            // looks 400 logical days ahead; a rest-day-only
            // signal still finds its occurrences inside it.
            for offset in 0...400 {
                guard found < NotificationBudget.limit,
                      let logicalDay = Calendar.current.date(
                        byAdding: .day, value: offset,
                        to: logicalToday) else { break }
                guard signal.targetDay.matches(
                    logicalDay: logicalDay,
                    overrides: overrides) else { continue }
                let date = boundary.notificationStart(
                    scheduledDay: logicalDay,
                    hour: signal.hour, minute: signal.minute)
                guard date > now.addingTimeInterval(1)
                else { continue }
                if let horizon,
                   date > now.addingTimeInterval(horizon) {
                    break
                }
                result.append(Occurrence(
                    signal: signal, date: date))
                found += 1
            }
        }
        return Array(result.sorted { $0.date < $1.date }
            .prefix(NotificationBudget.limit))
    }

    /// Rebuilds every time-signal reservation and returns
    /// how many normal notifications were reserved, so
    /// the caller can hand the remaining capacity to the
    /// remaining-item notifications.
    @discardableResult
    static func rebuild(
        signals: [TimeSignal], masterEnabled: Bool,
        hidesContent: Bool,
        overrides: [DayPeriodOverride],
        boundaryMinutes: Int,
        notificationBudget: Int,
        requestPermission: Bool
    ) async -> Int {
        generation += 1
        let currentGeneration = generation
        lastContext = (overrides, boundaryMinutes)
        let now = Date()
        let center = UNUserNotificationCenter.current()

        // Normal notifications: replace the whole set, the
        // same way the remaining-item scheduler does, so a
        // manual clear followed by 再作成 also restores
        // them and no stale reservation survives a change.
        let pending = await center.pendingNotificationRequests()
        let staleIDs = pending
            .filter { $0.identifier.hasPrefix(notificationIDPrefix) }
            .map(\.identifier)
        if !staleIDs.isEmpty {
            center.removePendingNotificationRequests(
                withIdentifiers: staleIDs)
        }
        var scheduledNotifications = 0
        if masterEnabled, notificationBudget > 0 {
            let desired = Array(occurrences(
                signals: signals, mode: .notification,
                overrides: overrides,
                boundaryMinutes: boundaryMinutes, now: now,
                horizon: 48 * 3600)
                .prefix(notificationBudget))
            if !desired.isEmpty {
                let settings = await center.notificationSettings()
                var authorized = settings.authorizationStatus
                    == .authorized
                    || settings.authorizationStatus == .provisional
                    || settings.authorizationStatus == .ephemeral
                if !authorized, requestPermission,
                   settings.authorizationStatus == .notDetermined {
                    authorized = (try? await center
                        .requestAuthorization(
                            options: [.alert, .sound, .badge]))
                        ?? false
                }
                if authorized {
                    for occurrence in desired {
                        let content = UNMutableNotificationContent()
                        content.title = hidesContent
                            ? "毎日ちょっとずつ"
                            : occurrence.signal.displayName
                        content.body = hidesContent
                            ? "お知らせがあります"
                            : "\(occurrence.signal.timeText)です"
                        content.sound = occurrence.signal
                            .announcement.sound.notificationSound
                        content.userInfo = [
                            "timeSignalID":
                                occurrence.signal.id.uuidString
                        ]
                        let components = Calendar.current
                            .dateComponents(
                                [.year, .month, .day,
                                 .hour, .minute, .second],
                                from: occurrence.date)
                        let trigger =
                            UNCalendarNotificationTrigger(
                                dateMatching: components,
                                repeats: false)
                        let request = UNNotificationRequest(
                            identifier: notificationID(
                                signal: occurrence.signal,
                                date: occurrence.date),
                            content: content, trigger: trigger)
                        if (try? await center.add(request)) != nil {
                            scheduledNotifications += 1
                        }
                    }
                }
            }
        }

        // AlarmKit alarms: outside the master switch and
        // the notification budget. Future alarms that are
        // no longer desired are cancelled; an alarm whose
        // time has passed is alerting (or stopped by the
        // user) and is never cancelled here.
        let desiredAlarms = occurrences(
            signals: signals, mode: .alarm,
            overrides: overrides,
            boundaryMinutes: boundaryMinutes, now: now)
        reconcileAlarms(
            desired: desiredAlarms, hidesContent: hidesContent,
            generation: currentGeneration, now: now)

        // Sound only: arm the next occurrence of each
        // signal. There is no silent-audio keep-alive and
        // no notification fallback: if the process is not
        // alive at the time, it simply does not ring.
        armSoundOnly(
            signals: signals, masterEnabled: masterEnabled,
            overrides: overrides,
            boundaryMinutes: boundaryMinutes, now: now)

        return scheduledNotifications
    }

    private static func notificationID(
        signal: TimeSignal, date: Date
    ) -> String {
        "\(notificationIDPrefix)\(signal.id.uuidString)."
            + "\(Int(date.timeIntervalSince1970))"
    }

    // MARK: - AlarmKit

    /// Deterministic alarm ID per signal and ring time,
    /// so re-reserving the same occurrence is idempotent
    /// and two signals at the same time never collide.
    private static func alarmID(
        signal: TimeSignal, date: Date
    ) -> UUID {
        var hash: UInt64 = 1469598103934665603
        let seed = signal.id.uuidString + "|"
            + String(Int(date.timeIntervalSince1970))
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in 0..<8 {
            bytes[index] = UInt8(
                (hash >> UInt64(index * 8)) & 0xff)
            bytes[index + 8] = UInt8(
                ((hash ^ 0x9e3779b97f4a7c15)
                    >> UInt64(index * 8)) & 0xff)
        }
        return NSUUID(uuidBytes: bytes) as UUID
    }

    private static func loadScheduledAlarms()
        -> [(id: UUID, date: Date)] {
        guard let raw = UserDefaults.standard
            .string(forKey: alarmsKey), !raw.isEmpty
        else { return [] }
        return raw.split(separator: ";").compactMap { part in
            let fields = part.split(separator: "|")
            guard fields.count == 2,
                  let id = UUID(uuidString: String(fields[0])),
                  let epoch = Double(fields[1]) else { return nil }
            return (id, Date(timeIntervalSince1970: epoch))
        }
    }

    private static func saveScheduledAlarms(
        _ alarms: [(id: UUID, date: Date)]
    ) {
        let raw = alarms.map {
            "\($0.id.uuidString)|\(Int($0.date.timeIntervalSince1970))"
        }.joined(separator: ";")
        UserDefaults.standard.set(raw, forKey: alarmsKey)
    }

    private static func reconcileAlarms(
        desired: [Occurrence], hidesContent: Bool,
        generation currentGeneration: Int, now: Date
    ) {
        let desiredByID = Dictionary(
            desired.map {
                (alarmID(signal: $0.signal, date: $0.date), $0)
            },
            uniquingKeysWith: { first, _ in first })
        var kept: [(id: UUID, date: Date)] = []
        for alarm in loadScheduledAlarms() {
            if alarm.date <= now {
                // Alerting or already stopped: never
                // cancel, just stop tracking it.
                continue
            }
            if desiredByID[alarm.id] != nil {
                kept.append(alarm)
            } else {
                AnnouncementAlarmScheduler.cancel(id: alarm.id)
            }
        }
        saveScheduledAlarms(kept)
        let keptIDs = Set(kept.map(\.id))
        for (id, occurrence) in desiredByID
        where !keptIDs.contains(id) {
            guard #available(iOS 26.0, *) else { continue }
            let title = hidesContent
                ? "毎日ちょっとずつ"
                : "\(occurrence.signal.displayName)"
                    + " \(occurrence.signal.timeText)"
            let sound = occurrence.signal.announcement.sound
            let date = occurrence.date
            Task {
                let scheduled = await AnnouncementAlarmScheduler
                    .schedule(
                        id: id, at: date,
                        title: title, sound: sound)
                guard scheduled else { return }
                if currentGeneration == generation {
                    var alarms = loadScheduledAlarms()
                    if !alarms.contains(where: { $0.id == id }) {
                        alarms.append((id, date))
                        saveScheduledAlarms(alarms)
                    }
                } else if date > Date() {
                    // Superseded while reserving; the newer
                    // rebuild owns the desired set.
                    AnnouncementAlarmScheduler.cancel(id: id)
                }
            }
        }
    }

    // MARK: - Sound only

    private static func armSoundOnly(
        signals: [TimeSignal], masterEnabled: Bool,
        overrides: [DayPeriodOverride],
        boundaryMinutes: Int, now: Date
    ) {
        for item in soundWorkItems { item.cancel() }
        soundWorkItems = []
        guard masterEnabled else { return }
        // The next occurrence of each signal, so several
        // signals at the same time each get their ring.
        var nextBySignal: [UUID: Occurrence] = [:]
        for occurrence in occurrences(
            signals: signals, mode: .soundOnly,
            overrides: overrides,
            boundaryMinutes: boundaryMinutes, now: now)
        where nextBySignal[occurrence.signal.id] == nil {
            nextBySignal[occurrence.signal.id] = occurrence
        }
        for occurrence in nextBySignal.values {
            let signalID = occurrence.signal.id
            let date = occurrence.date
            let item = DispatchWorkItem {
                Task { @MainActor in
                    ringSoundOnly(signalID: signalID, date: date)
                }
            }
            soundWorkItems.append(item)
            DispatchQueue.main.asyncAfter(
                deadline: .now()
                    + max(0, date.timeIntervalSinceNow),
                execute: item)
        }
    }

    private static func ringSoundOnly(
        signalID: UUID, date: Date
    ) {
        // A work item that ran very late (the process was
        // suspended) must not ring an old time signal,
        // the same guard the Pomodoro sound-only ring
        // uses.
        guard Date().timeIntervalSince(date) <= 10,
              let settings = RemainingNotificationSettings.load(),
              let signal = settings.timeSignals.first(
                where: { $0.id == signalID }),
              signal.isEnabled,
              signal.announcement.mode == .soundOnly,
              settings.effectiveMasterEnabled
        else {
            rearmSoundOnly()
            return
        }
        PomodoroAmbientSoundPlayer.shared.playAnnouncementSound(
            signal.announcement.sound)
        rearmSoundOnly()
    }

    private static func rearmSoundOnly() {
        guard let context = lastContext,
              let settings = RemainingNotificationSettings.load()
        else { return }
        armSoundOnly(
            signals: settings.timeSignals,
            masterEnabled: settings.effectiveMasterEnabled,
            overrides: context.overrides,
            boundaryMinutes: context.boundaryMinutes,
            now: Date())
    }
}

/// One time-signal row in the notification settings: memo
/// (or 「時報」), the summary, and the on/off toggle, in
/// the same shape as a remaining-notification rule row.
/// The row itself opens the editor; deletion asks first.
struct TimeSignalRow: View {
    let signal: TimeSignal
    let onEdit: () -> Void
    let onToggle: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onEdit) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(signal.displayName)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(signal.summaryText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Toggle("", isOn: Binding(
                get: { signal.isEnabled },
                set: onToggle))
                .labelsHidden()
        }
        .padding(.vertical, 2)
    }
}

/// Adds or edits one time signal. A new signal starts
/// enabled, 対象の日 unspecified, normal notification
/// with the chime; the time is chosen here. The
/// announcement rows and the preview are the shared ones
/// the Pomodoro phase end uses.
struct TimeSignalEditView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TimeSignal
    @State private var alarmAuthorizationGranted: Bool?
    @State private var confirmingDelete = false
    private let isNew: Bool
    private let onSave: (TimeSignal) -> Void
    private let onDelete: (() -> Void)?

    init(
        signal: TimeSignal, isNew: Bool,
        onSave: @escaping (TimeSignal) -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        _draft = State(initialValue: signal)
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("時報を使う", isOn: $draft.isEnabled)
                    DatePicker(
                        "時刻",
                        selection: Binding(
                            get: {
                                Calendar.current.date(
                                    bySettingHour: draft.hour,
                                    minute: draft.minute,
                                    second: 0, of: Date())
                                    ?? Date()
                            },
                            set: { date in
                                let parts = Calendar.current
                                    .dateComponents(
                                        [.hour, .minute],
                                        from: date)
                                draft.hour = parts.hour ?? draft.hour
                                draft.minute =
                                    parts.minute ?? draft.minute
                            }),
                        displayedComponents: .hourAndMinute)
                    Picker("対象の日", selection: $draft.targetDay) {
                        ForEach(
                            RemainingNotificationTargetDay.allCases
                        ) { day in
                            Text(day.label).tag(day)
                        }
                    }
                    TextField("メモ（空なら「時報」）",
                              text: $draft.memo)
                } footer: {
                    Text("同じ時刻の時報を複数登録できます。対象の日は、通常の日／休みの日の登録と祝日・曜日で決まります。")
                }
                Section {
                    AnnouncementSettingsRows(
                        title: "鳴らし方",
                        soundTitle: "音",
                        alert: $draft.announcement,
                        onModeChanged: { mode in
                            if mode == .alarm {
                                Task {
                                    alarmAuthorizationGranted =
                                        await AnnouncementAlarmScheduler
                                            .requestAuthorization()
                                }
                            }
                        })
                } header: {
                    Text("鳴らし方")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("「音だけ鳴らす」は通知を出さずに音だけ鳴らします。アプリが止められていると鳴らないことがあります（通常通知には変わりません）。")
                        Text("「マナーモードでも音源を鳴らす」はアラーム表示と停止ボタンが出て、止めるまで繰り返されることがあります。通知全体がオフでも鳴ります。")
                        if draft.announcement.mode == .alarm {
                            Text(AnnouncementAlarmScheduler
                                .authorizationNote(
                                    granted:
                                        alarmAuthorizationGranted))
                        }
                    }
                }
                if let onDelete {
                    Section {
                        Button("この時報を削除", role: .destructive) {
                            confirmingDelete = true
                        }
                    }
                }
            }
            .confirmationDialog(
                "この時報を削除しますか？",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button("削除する", role: .destructive) {
                    onDelete?()
                    dismiss()
                }
                Button("やめる", role: .cancel) {}
            } message: {
                Text("\(draft.displayName)（\(draft.summaryText)）を削除します。")
            }
            .navigationTitle(isNew ? "時報を追加" : "時報を編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "追加" : "保存") {
                        onSave(draft)
                        dismiss()
                    }
                }
            }
            .onAppear {
                alarmAuthorizationGranted =
                    AnnouncementAlarmScheduler.authorizationGranted
            }
        }
    }
}
