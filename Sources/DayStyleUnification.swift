import Foundation

/// The one-time conversion, on the first launch after
/// updating, of the older dedicated 通常の日 / 休みの日
/// forms to the unified named-過ごし方 form every style
/// shares now:
///
/// - notification rules and time signals
///   (`normalOnly` / `restOnly` -> `style:normal` /
///   `style:rest`);
/// - tag target selections (`normalDays` / `restDays`
///   kinds -> the named-style kind);
/// - task definitions, deleted definitions, frozen
///   definition versions and templates in the database
///   (the dedicated repeat kinds -> the named-style
///   kinds, ○日目 / 最後の日 included), and reminders;
/// - 休みの日's calendar destination and event title,
///   which the style itself now holds alone: an empty
///   field on the style takes the older
///   single-destination setting's value, which is what
///   the old fallback already showed. The older setting
///   values themselves are left stored, unread.
///
/// Every reader also converts the older form as it
/// decodes, so an older backup restored later, an older
/// import file and a shortcut made earlier all read in
/// the unified form without this pass; this pass only
/// rewrites what is already stored, once, so the stored
/// form itself is unified. The days each setting
/// matches do not change.
///
/// A part whose stored value cannot be read is left
/// exactly as it is and the pass is not marked done, so
/// a later launch retries it; nothing unreadable is
/// overwritten with initial values here. The pass runs
/// only on a normal startup (see `StartupGateView`), so
/// protected data is never touched.
enum DayStyleUnificationMigration {
    private static let doneKey =
        "pocketLink.dayStyleUnification.v1.done"

    static func runIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        var complete = true

        // 過ごし方 list, with 休みの日's calendar fields
        // filled from the older single-destination
        // settings where the style's own field is empty
        // (the value the old fallback showed). When no
        // list is stored yet, `loadAll` already inherits
        // those settings whole.
        if DayStyleStore.hasUnreadableStoredValue() {
            complete = false
        } else {
            var styles = DayStyleStore.loadAll()
            if let index = styles.firstIndex(
                where: { $0.id == "rest" }) {
                if styles[index].calendarDestinationID
                    .isEmpty {
                    styles[index].calendarDestinationID =
                        AppSettings.string(.holidayCalendarID)
                }
                if styles[index].calendarDestinationName
                    .isEmpty {
                    styles[index].calendarDestinationName =
                        AppSettings.string(
                            .holidayCalendarName)
                }
                if styles[index].eventTitle.isEmpty {
                    styles[index].eventTitle =
                        HolidayCalendarSettings.normalizedTitle(
                            AppSettings.string(
                                .holidayCalendarEventTitle))
                }
            }
            DayStyleStore.saveAll(styles)
        }

        // Notification rules and time signals: decoding
        // already converted the target days; saving
        // writes the unified form back.
        if RemainingNotificationSettings
            .hasUnreadableStoredValue {
            complete = false
        } else if let settings =
            RemainingNotificationSettings.load() {
            settings.save()
        }

        // Tag target selections. An empty stored value
        // means the older weekday-only form still derives
        // the selections; that meaning is kept as it is
        // and nothing is materialised here.
        let selectionsRaw = AppSettings.string(
            .badgeDaySelectionsByTag)
        if !selectionsRaw.isEmpty {
            if let selections = StoredJSON
                .loadStringEncoded(
                    [String: DaySelection].self,
                    raw: selectionsRaw) {
                AppSettings.set(
                    .string(StoredJSON.stringEncoded(
                        selections) ?? selectionsRaw),
                    for: .badgeDaySelectionsByTag)
            } else {
                complete = false
            }
        }

        // Task definitions, deleted definitions, frozen
        // versions, templates and reminders in the
        // database: decoding converted their repeats;
        // writing the same data back stores the unified
        // form (and the repeat-kind column with it).
        // Rows that cannot be read are preserved by the
        // database writes themselves, and the pass stays
        // unfinished while any exist, so it retries once
        // they can be read.
        if CoreDatabase.databaseExists {
            if CoreDatabase.unreadableDataRowCount() == nil {
                complete = false
            } else {
                let taskData = CoreDatabase.loadTaskData()
                if !taskData.definitions.isEmpty
                    || !taskData.deletedDefinitions.isEmpty
                    || !taskData.templates.isEmpty
                    || !taskData.versions.isEmpty {
                    CoreDatabase.saveTaskData(taskData)
                }
                let reminders = CoreDatabase.loadReminders()
                if !reminders.isEmpty {
                    CoreDatabase.saveReminders(reminders)
                }
                if (CoreDatabase.unreadableDataRowCount()
                    ?? 0) > 0 {
                    complete = false
                }
            }
        }

        // A task definition waiting for the confirmation
        // screen (handed over by a shortcut or a link).
        if let pending = StoredJSON.load(
            TaskDefinition.self,
            key: TaskAddPermission.pendingConfirmationKey,
            defaults: defaults) {
            StoredJSON.save(
                pending,
                key: TaskAddPermission.pendingConfirmationKey,
                defaults: defaults)
        }

        if complete {
            defaults.set(true, forKey: doneKey)
        }
    }
}
