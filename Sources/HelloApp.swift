import SwiftUI
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        CoreDatabase.registerDayPeriodHandlers()
        RemainingNotificationSettings.prepareExistingUserFlag()
        WatchSyncManager.shared.activate()
        NetworkActivityOverlay.installIfNeeded()
        ThermalDiagnosticMonitor.shared.start()
        AutoLockPreventer.shared.start()
        RemainingNotificationActionHandler.registerCategories()
        DiagnosticRecordingStore.mirrorCurrentValue()
        UNUserNotificationCenter.current().delegate = self
        application.shortcutItems = [
            UIApplicationShortcutItem(type: "todayRemaining", localizedTitle: "今日の残り", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "pawprint.fill")),
            UIApplicationShortcutItem(type: "add", localizedTitle: "追加", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "plus")),
            UIApplicationShortcutItem(type: "refreshAll", localizedTitle: "全更新", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "arrow.clockwise")),
            UIApplicationShortcutItem(type: "pomodoro", localizedTitle: "ポモドーロ", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "timer"))
        ]
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        // Forget only the cached startup decision so a
        // temporary failure before the first unlock is
        // rechecked now that the app is in the foreground.
        CoreDatabase.invalidatePreparationCache()
        // The scene may not have existed at launch; the
        // overlay also installs itself on scene activation.
        NetworkActivityOverlay.installIfNeeded()
        AutoLockPreventer.shared.start()
        guard !StartupGuard.blocksDerivedRebuild else { return }
        // Launch / foreground return: an auto-started phase
        // is saved and synced to every surface here, even
        // before (or without) the list screen refreshing.
        PomodoroSyncCoordinator.reconcile(
            source: "前面復帰", forceSync: true)
    }

    func applicationProtectedDataDidBecomeAvailable(
        _ application: UIApplication
    ) {
        CoreDatabase.invalidatePreparationCache()
    }

    /// This app is scene-based (SwiftUI WindowGroup),
    /// so iOS delivers home-icon long-press taps to
    /// the scene, not to the app delegate: a cold
    /// launch carries the item in the connecting
    /// options and a warm one calls the scene
    /// delegate's performActionFor. The old
    /// app-delegate receivers (launchOptions /
    /// application performActionFor) never fired
    /// here, so they are removed rather than kept
    /// as a second, misleading route.
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(
            name: nil,
            sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    /// The one route every home-icon long-press tap
    /// takes, cold or warm. ポモドーロ joins the
    /// existing pendingOpenPomodoro route (the same
    /// one a Pomodoro notification takes, Face ID
    /// hold included); the rest join
    /// pendingIntentAction, which ContentView
    /// already holds while locked.
    static func handleShortcut(
        _ shortcutItem: UIApplicationShortcutItem
    ) {
        PageDiagnostic.record(
            "ホームアイコン長押し 種別="
                + shortcutItem.type)
        let defaults = UserDefaults.standard
        if shortcutItem.type == "pomodoro" {
            defaults.set(
                true,
                forKey: "pocketLink.pendingOpenPomodoro")
            NotificationCenter.default.post(
                name: Notification.Name(
                    "pocketLink.openPomodoro"),
                object: nil)
            return
        }
        defaults.set(shortcutItem.type, forKey: "pocketLink.pendingIntentAction")
        defaults.set("", forKey: "pocketLink.pendingIntentValue")
        NotificationCenter.default.post(name: Notification.Name("pocketLink.pendingIntentAction"), object: nil)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        // Notification taps/actions reattach any Live Activity that
        // iOS dismissed while the app was away, and reconcile
        // an auto-started phase to every surface (widgets
        // force-reloaded) through the one coordinator.
        await PomodoroSyncCoordinator.reconcileAndWait(
            source: "通知タップ", forceSync: true)
        await StartedEntryLiveActivityActionHandler.syncCurrentStoredAndWait()
        let userInfo = response.notification.request.content.userInfo
        // A plain tap that opens a screen in the app: remember
        // which delivered notification it was. ContentView
        // removes exactly that one after the screen actually
        // opens (after Face ID unlock, when locked). If the
        // destination is gone, the list opens instead and the
        // tapped notification is still removed; a failed
        // Face ID unlock keeps it.
        // Action buttons and shortcut launches do not count.
        if response.actionIdentifier
            == UNNotificationDefaultActionIdentifier,
           userInfo["shortcutName"] == nil {
            UserDefaults.standard.set(
                response.notification.request.identifier,
                forKey: "pocketLink.pendingTappedNotificationID")
        }
        if userInfo["kind"] as? String == "pomodoro" {
            UserDefaults.standard.set(true, forKey: "pocketLink.pendingOpenPomodoro")
            NotificationCenter.default.post(name: Notification.Name("pocketLink.openPomodoro"), object: nil)
            return
        }
        if userInfo["kind"] as? String == "aggregate" {
            switch response.actionIdentifier {
            case RemainingNotificationActionHandler.stopActionID:
                RemainingNotificationActionHandler.handleStop(userInfo: userInfo)
            case RemainingNotificationActionHandler.snoozeActionID:
                await RemainingNotificationActionHandler.handleSnooze(
                    content: response.notification.request.content,
                    userInfo: userInfo
                )
            default:
                UserDefaults.standard.set("すべて", forKey: "pocketLink.pendingRemainingTag")
                NotificationCenter.default.post(name: Notification.Name("pocketLink.openRemainingList"), object: nil)
            }
            return
        }
        if userInfo["kind"] as? String == "siteTiming" {
            switch response.actionIdentifier {
            case RemainingNotificationActionHandler.startActionID:
                handleSiteTimingNotificationAction(userInfo: userInfo, action: "start")
            case RemainingNotificationActionHandler.completeActionID:
                handleSiteTimingNotificationAction(userInfo: userInfo, action: "complete")
            case RemainingNotificationActionHandler.skipActionID:
                handleSiteTimingNotificationAction(userInfo: userInfo, action: "skip")
            case RemainingNotificationActionHandler.stopActionID:
                RemainingNotificationActionHandler.handleStop(userInfo: userInfo)
            case RemainingNotificationActionHandler.snoozeActionID:
                await RemainingNotificationActionHandler.handleSnooze(
                    content: response.notification.request.content,
                    userInfo: userInfo
                )
            default:
                // Plain tap: open the site itself. The tag
                // stays as the fallback list if it is gone.
                let defaults = UserDefaults.standard
                defaults.set(userInfo["tag"] as? String ?? "すべて", forKey: "pocketLink.pendingRemainingTag")
                if let entryID = userInfo["entryID"] as? String,
                   entryID.hasPrefix("site-") {
                    defaults.set(String(entryID.dropFirst(5)),
                                 forKey: "pocketLink.pendingNotificationSiteID")
                } else {
                    defaults.removeObject(
                        forKey: "pocketLink.pendingNotificationSiteID")
                }
                defaults.removeObject(
                    forKey: "pocketLink.pendingNotificationTaskOccurrenceID")
                defaults.removeObject(
                    forKey: "pocketLink.pendingNotificationTaskDefinitionID")
                defaults.removeObject(
                    forKey: "pocketLink.pendingNotificationTaskScheduledDay")
                NotificationCenter.default.post(name: Notification.Name("pocketLink.openRemainingList"), object: nil)
            }
            return
        }
        if userInfo["kind"] as? String == "task" {
            switch response.actionIdentifier {
            case RemainingNotificationActionHandler.startActionID:
                await handleTaskNotificationAction(userInfo: userInfo, action: "start")
            case RemainingNotificationActionHandler.pauseActionID:
                await handleTaskNotificationAction(userInfo: userInfo, action: "pause")
            case RemainingNotificationActionHandler.completeActionID:
                await handleTaskNotificationAction(userInfo: userInfo, action: "complete")
            case RemainingNotificationActionHandler.skipActionID:
                await handleTaskNotificationAction(userInfo: userInfo, action: "skip")
            case RemainingNotificationActionHandler.stopActionID:
                RemainingNotificationActionHandler.handleStop(userInfo: userInfo)
            case RemainingNotificationActionHandler.snoozeActionID:
                await RemainingNotificationActionHandler.handleSnooze(
                    content: response.notification.request.content,
                    userInfo: userInfo
                )
            default:
                // Plain tap: open the task itself. The tag
                // stays as the fallback list if it is gone.
                // definitionID + scheduledDay resolve a
                // reservation made before the occurrence
                // existed, as the action buttons already do.
                let defaults = UserDefaults.standard
                defaults.set(userInfo["tag"] as? String ?? "すべて", forKey: "pocketLink.pendingRemainingTag")
                if let occurrenceID = userInfo["occurrenceID"] as? String {
                    defaults.set(occurrenceID,
                        forKey: "pocketLink.pendingNotificationTaskOccurrenceID")
                } else {
                    defaults.removeObject(
                        forKey: "pocketLink.pendingNotificationTaskOccurrenceID")
                }
                if let definitionID = userInfo["definitionID"] as? String {
                    defaults.set(definitionID,
                        forKey: "pocketLink.pendingNotificationTaskDefinitionID")
                } else {
                    defaults.removeObject(
                        forKey: "pocketLink.pendingNotificationTaskDefinitionID")
                }
                if let scheduledDay = userInfo["scheduledDay"] as? String {
                    defaults.set(scheduledDay,
                        forKey: "pocketLink.pendingNotificationTaskScheduledDay")
                } else {
                    defaults.removeObject(
                        forKey: "pocketLink.pendingNotificationTaskScheduledDay")
                }
                defaults.removeObject(
                    forKey: "pocketLink.pendingNotificationSiteID")
                NotificationCenter.default.post(name: Notification.Name("pocketLink.openRemainingList"), object: nil)
            }
            return
        }
        if userInfo["kind"] as? String == "remaining" {
            switch response.actionIdentifier {
            case RemainingNotificationActionHandler.stopActionID:
                RemainingNotificationActionHandler.handleStop(userInfo: userInfo)
            case RemainingNotificationActionHandler.snoozeActionID:
                await RemainingNotificationActionHandler.handleSnooze(
                    content: response.notification.request.content,
                    userInfo: userInfo
                )
            default:
                UserDefaults.standard.set(userInfo["tag"] as? String ?? "すべて", forKey: "pocketLink.pendingRemainingTag")
                NotificationCenter.default.post(name: Notification.Name("pocketLink.openRemainingList"), object: nil)
            }
            return
        }
        if userInfo["kind"] as? String == "backup" {
            // Open settings on the data tab, where export lives.
            UserDefaults.standard.set(true, forKey: "pocketLink.pendingOpenSettings")
            NotificationCenter.default.post(name: Notification.Name("pocketLink.openSettings"), object: nil)
            return
        }
        // A reminder opens its chosen site, or the list as it
        // was left when it has none. Reminders delivered
        // before the kind was recorded are recognised by
        // their identifier, so they land in the same place.
        if userInfo["kind"] as? String == "reminder"
            || response.notification.request.identifier
                .hasPrefix("reminder.") {
            let defaults = UserDefaults.standard
            defaults.removeObject(
                forKey: "pocketLink.pendingOpenSettings")
            if let linkID = userInfo["linkID"] as? String,
               !linkID.isEmpty {
                defaults.removeObject(
                    forKey: "pocketLink.pendingOpenList")
                defaults.set(
                    linkID,
                    forKey: "pocketLink.pendingOpenLinkID")
                NotificationCenter.default.post(
                    name: Notification.Name(
                        "pocketLink.openPendingLink"),
                    object: nil)
            } else {
                defaults.removeObject(
                    forKey: "pocketLink.pendingOpenLinkID")
                defaults.set(
                    true, forKey: "pocketLink.pendingOpenList")
                NotificationCenter.default.post(
                    name: Notification.Name(
                        "pocketLink.openList"),
                    object: nil)
            }
            return
        }
        if let linkID = response.notification.request.content.userInfo["linkID"] as? String, !linkID.isEmpty {
            UserDefaults.standard.set(linkID, forKey: "pocketLink.pendingOpenLinkID")
            NotificationCenter.default.post(name: Notification.Name("pocketLink.openPendingLink"), object: nil)
            return
        }
        if let name = response.notification.request.content.userInfo["shortcutName"] as? String,
           !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            TaskShortcutLauncher.run(name)
            return
        }
        UserDefaults.standard.set(true, forKey: "pocketLink.pendingOpenSettings")
        NotificationCenter.default.post(name: Notification.Name("pocketLink.openSettings"), object: nil)
    }

    /// Applies a task notification's 完了 / また今度 action, then asks
    /// the app to reschedule notifications.
    private func handleTaskNotificationAction(userInfo: [AnyHashable: Any], action: String) async {
        if let occurrenceIDText = userInfo["occurrenceID"] as? String,
           let occurrenceID = UUID(uuidString: occurrenceIDText) {
            var applied = TaskStore.applyNotificationAction(occurrenceID: occurrenceID, action: action)
            if !applied,
               let definitionIDText = userInfo["definitionID"] as? String,
               let definitionID = UUID(uuidString: definitionIDText),
               let scheduledDayText = userInfo["scheduledDay"] as? String,
               let scheduledDayEpoch = Double(scheduledDayText) {
                // The reservation was made before this occurrence existed,
                // so its ID is a placeholder. Generating due occurrences
                // and resolving by definition + scheduled day finds the
                // real occurrence to complete or skip.
                let scheduledDay = Calendar.current.startOfDay(
                    for: Date(timeIntervalSince1970: scheduledDayEpoch)
                )
                let resolvedID = await MainActor.run { () -> UUID? in
                    let store = TaskStore()
                    return store.occurrences.first {
                        $0.definitionID == definitionID
                            && !$0.manuallyCreated
                            && Calendar.current.startOfDay(for: $0.scheduledDay) == scheduledDay
                            && $0.status == .pending
                    }?.id
                }
                if let resolvedID {
                    applied = TaskStore.applyNotificationAction(occurrenceID: resolvedID, action: action)
                }
            }
            _ = applied
        }
        if action != "start" {
            RemainingNotificationActionHandler.removePendingTaskNotifications(userInfo: userInfo)
        }
        await MainActor.run {
            NotificationCenter.default.post(
                name: Notification.Name("pocketLink.notificationsChanged"),
                object: nil
            )
            StartedEntryLiveActivityActionHandler.syncCurrentStored()
        }
        await BackgroundHomeUpdater.runIfAppNotActive()
    }

    private func handleSiteTimingNotificationAction(userInfo: [AnyHashable: Any], action: String) {
        if let entryID = userInfo["entryID"] as? String,
           entryID.hasPrefix("site-"),
           let itemID = UUID(uuidString: String(entryID.dropFirst(5))) {
            _ = LinkStore.applyTimingNotificationAction(itemID: itemID, action: action)
        }
        if action != "start" {
            RemainingNotificationActionHandler.removePendingTimingNotifications(userInfo: userInfo)
        }
        NotificationCenter.default.post(
            name: Notification.Name("pocketLink.notificationsChanged"),
            object: nil
        )
        Task { @MainActor in
            StartedEntryLiveActivityActionHandler.syncCurrentStored()
            await BackgroundHomeUpdater.runIfAppNotActive()
        }
    }
}

/// 「自動ロックを止める時間」: while the app is
/// in the foreground, the screen's automatic
/// lock (the idle timer) is held off for the
/// chosen minutes after the last user
/// operation, then handed back to iOS's usual
/// auto-lock. Nothing is force-locked at the
/// end, and leaving the app hands it back at
/// once. This is the screen's idle timer only;
/// it has nothing to do with the Face ID lock,
/// the lock screen or Live Activity.
///
/// An operation is a touch anywhere in the app
/// (the novel screen's WebView and sheets
/// included, through one recognizer on each
/// window that never cancels or delays the
/// touch), a key press, or text changing in a
/// text field / text view (the software
/// keyboard's own window is outside the app,
/// so its taps never reach the recognizer;
/// the text they produce does). Movement the
/// user did not make — auto-scroll and the
/// like — is not an operation and never
/// restarts the count.
@MainActor
final class AutoLockPreventer {
    static let shared = AutoLockPreventer()

    private var started = false
    private var expiryTimer: Timer?
    private var lastKnownMinutes: Int?
    private var recognizers: [ObjectIdentifier: UserOperationRecognizer] = [:]

    private init() {}

    /// Idempotent: the app delegate starts it at
    /// launch and again on becoming active, so a
    /// window that did not exist yet at launch
    /// still gets its recognizer.
    func start() {
        installRecognizers()
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil)
        center.addObserver(
            self,
            selector: #selector(applicationWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil)
        center.addObserver(
            self,
            selector: #selector(userDefaultsDidChange),
            name: UserDefaults.didChangeNotification,
            object: nil)
        center.addObserver(
            self,
            selector: #selector(noteUserOperation),
            name: UITextField.textDidChangeNotification,
            object: nil)
        center.addObserver(
            self,
            selector: #selector(noteUserOperation),
            name: UITextView.textDidChangeNotification,
            object: nil)
        restartCounting()
    }

    private var minutes: Int {
        let value = AppSettings.int(.autoLockPreventMinutes)
        return AppSettings.choices(.autoLockPreventMinutes)
            .contains { Int($0.value) == value } ? value : 0
    }

    @objc private func applicationDidBecomeActive() {
        installRecognizers()
        restartCounting()
    }

    @objc private func applicationWillResignActive() {
        stopPreventing()
    }

    /// The setting itself changing (the settings
    /// row, a reset, a restore) restarts the
    /// count from that moment. Other defaults
    /// writes leave the count alone.
    @objc private func userDefaultsDidChange() {
        guard minutes != lastKnownMinutes else { return }
        restartCounting()
    }

    @objc func noteUserOperation() {
        guard UIApplication.shared.applicationState == .active
        else { return }
        restartCounting()
    }

    private func restartCounting() {
        lastKnownMinutes = minutes
        expiryTimer?.invalidate()
        expiryTimer = nil
        guard minutes > 0,
              UIApplication.shared.applicationState == .active
        else {
            UIApplication.shared.isIdleTimerDisabled = false
            return
        }
        UIApplication.shared.isIdleTimerDisabled = true
        let timer = Timer(
            timeInterval: TimeInterval(minutes * 60),
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stopPreventing()
            }
        }
        // The common modes keep the expiry exact
        // while a scroll is tracking.
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    private func stopPreventing() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func installRecognizers() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene
            else { continue }
            for window in windowScene.windows {
                let key = ObjectIdentifier(window)
                if recognizers[key] == nil {
                    let recognizer = UserOperationRecognizer {
                        [weak self] in
                        self?.noteUserOperation()
                    }
                    window.addGestureRecognizer(recognizer)
                    recognizers[key] = recognizer
                }
            }
        }
        // Drop recognizers whose window is gone.
        recognizers = recognizers.filter {
            $0.value.view != nil
        }
    }
}

/// Reports every touch and key press without
/// taking part in them: it never cancels,
/// delays or recognises, so scrolling, taps
/// and the WebView's own gestures run exactly
/// as before, beside it.
private final class UserOperationRecognizer:
    UIGestureRecognizer, UIGestureRecognizerDelegate {
    private let onOperation: () -> Void

    init(onOperation: @escaping () -> Void) {
        self.onOperation = onOperation
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(
        _ touches: Set<UITouch>, with event: UIEvent
    ) {
        fire()
    }

    override func touchesMoved(
        _ touches: Set<UITouch>, with event: UIEvent
    ) {
        fire()
    }

    override func pressesBegan(
        _ presses: Set<UIPress>, with event: UIPressesEvent
    ) {
        fire()
        super.pressesBegan(presses, with: event)
    }

    private func fire() {
        // Reported by hand while the recognizer
        // stays in the possible state, so it can
        // report again for the next touch
        // without a reset cycle.
        onOperation()
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

/// Receives home-icon long-press taps for the
/// SwiftUI scene: the connecting options on a cold
/// launch, performActionFor while the app is in
/// the background. Both hand the item to the one
/// AppDelegate.handleShortcut route. SwiftUI still
/// creates and owns the window; this delegate
/// creates nothing.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let shortcutItem = connectionOptions.shortcutItem {
            AppDelegate.handleShortcut(shortcutItem)
        }
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        AppDelegate.handleShortcut(shortcutItem)
        completionHandler(true)
    }
}

@main
struct HelloApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(AppSettings.key(.appearanceMode)) private var appearanceModeRaw = AppSettings.defaultString(.appearanceMode)

    private var appearanceColorScheme: ColorScheme? {
        switch appearanceModeRaw {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup {
            StartupGateView()
                .preferredColorScheme(appearanceColorScheme)
        }
    }
}

/// Runs the read-only startup check before ContentView (and its
/// stores) exist, so nothing is seeded, saved, pruned or rebuilt
/// before the user has seen a contradiction.
private struct StartupGateView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var evaluation = StartupGuard.evaluateDetailed()
    @State private var proceeded = false
    @State private var migrationError: String?
    @State private var migrationAttempt = 0
    @State private var startupError: String?

    var body: some View {
        if proceeded || evaluation.decision == .normal {
            ContentView()
                .onAppear {
                    if evaluation.decision == .normal {
                        // Finish a migration interrupted after
                        // marking (legacy deletion), then run
                        // the usual startup work.
                        try? CoreDatabase.migrateIfNeeded()
                        // First launch after updating:
                        // rewrite the older dedicated
                        // 通常の日 / 休みの日 forms in the
                        // unified named-過ごし方 form, once.
                        // Readers convert the older form
                        // either way; this settles the
                        // stored form itself.
                        DayStyleUnificationMigration
                            .runIfNeeded()
                        StartupGuard.clearProtectedUnits()
                        _ = StartupGuard.createMarker()
                        CoreDatabase.finalizeExpiredSiteDeletions()
                    }
                }
        } else if evaluation.decision == .migrationRequired {
            VStack(spacing: 16) {
                ProgressView()
                Text("データを移行しています")
                    .font(.headline)
                Text("終わるまでこの画面でお待ちください。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let errorText = migrationError {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                    Button("もう一度試す") {
                        migrationError = nil
                        migrationAttempt += 1
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .task(id: migrationAttempt) {
                guard migrationError == nil else { return }
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try CoreDatabase.migrateIfNeeded()
                    }.value
                    evaluation = StartupGuard.evaluateDetailed()
                    if evaluation.decision == .migrationRequired {
                        migrationError =
                            "移行できませんでした。元のデータは消していません。"
                    }
                } catch {
                    PageDiagnostic.record(
                        "移行失敗 " + String(describing: error))
                    migrationError =
                        "移行できませんでした。元のデータは消していません。"
                }
            }
        } else {
            StartupGuardView(
                decision: evaluation.decision,
                errorMessage: startupError,
                onInitialData: {
                    // Initial sites are added only after a
                    // usable database exists. If the existing
                    // database cannot be read, nothing is
                    // created, marked or overwritten; the user
                    // can still choose restore / use as is.
                    do {
                        seedNewInstallSettingsIfNeeded()
                        _ = try CoreDatabase.createEmptyDatabase()
                        StartupGuard.clearProtectedUnits()
                        insertInitialData()
                        startupError = nil
                        proceeded = true
                    } catch {
                        PageDiagnostic.record(
                            "初期データ投入失敗 "
                            + String(describing: error))
                        startupError =
                            "初期データを入れられませんでした。元のデータは消していません。"
                    }
                },
                onUseAsIs: {
                    // Touch nothing that was not found: protect
                    // those units, keep using what was read. For
                    // a new install / marker-only anomaly, the
                    // user's choice is what allows creating DB.
                    if evaluation.decision == .firstLaunch
                        || !CoreDatabase.databaseExists {
                        do {
                            seedNewInstallSettingsIfNeeded()
                            _ = try CoreDatabase
                                .createEmptyDatabase()
                            StartupGuard.clearProtectedUnits()
                            startupError = nil
                            proceeded = true
                        } catch {
                            PageDiagnostic.record(
                                "データベース作成失敗 "
                                + String(describing: error))
                            startupError =
                                "データベースを作れませんでした。元のデータは消していません。"
                        }
                    } else if evaluation.protectedUnits.count
                        == StartupGuard.Unit.allCases.count {
                        // Every unit is unreadable: entering
                        // the normal screen would look empty
                        // and invite rebuilding derived copies
                        // from that empty state. Stay on a
                        // retry screen instead.
                        StartupGuard.setProtectedUnits(
                            evaluation.protectedUnits)
                        evaluation = StartupGuard.Evaluation(
                            decision: .temporarilyUnavailable(
                                evaluation.decision.messages.isEmpty
                                    ? ["データベース：今は保存データを読めません。端末のロック解除後に開き直してください。"]
                                    : evaluation.decision.messages),
                            unitStates: evaluation.unitStates,
                            protectedUnits: evaluation.protectedUnits,
                            markerExists: evaluation.markerExists)
                    } else {
                        StartupGuard.setProtectedUnits(
                            evaluation.protectedUnits)
                        if evaluation.protectedUnits.isEmpty {
                            // The data read fine; only the
                            // marker was missing.
                            _ = StartupGuard.createMarker()
                        }
                        proceeded = true
                    }
                },
                onRestore: {
                    if evaluation.decision == .firstLaunch
                        || !CoreDatabase.databaseExists {
                        do {
                            seedNewInstallSettingsIfNeeded()
                            _ = try CoreDatabase
                                .createEmptyDatabase()
                            StartupGuard.clearProtectedUnits()
                        } catch {
                            PageDiagnostic.record(
                                "データベース作成失敗 "
                                + String(describing: error))
                            startupError =
                                "データベースを作れませんでした。元のデータは消していません。"
                            return
                        }
                    } else {
                        // Protection is lifted when the
                        // confirmed restore actually begins.
                        StartupGuard.setProtectedUnits(
                            evaluation.protectedUnits)
                    }
                    UserDefaults.standard.set(
                        true, forKey: "pocketLink.pendingOpenSettings")
                    proceeded = true
                },
                onRetry: {
                    retryEvaluation()
                })
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, !proceeded {
                    retryEvaluation()
                }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication
                    .protectedDataDidBecomeAvailableNotification)
            ) { _ in
                if !proceeded {
                    retryEvaluation()
                }
            }
        }
    }

    /// Forgets the cached decision (not any data) and
    /// reads the saved data again.
    private func retryEvaluation() {
        CoreDatabase.invalidatePreparationCache()
        startupError = nil
        evaluation = StartupGuard.evaluateDetailed()
        if evaluation.decision == .normal {
            StartupGuard.clearProtectedUnits()
        }
    }

    /// Seeds new-install-only settings, but only for a
    /// genuine first launch. An existing install that lost
    /// its database must not gain new-install defaults.
    private func seedNewInstallSettingsIfNeeded() {
        guard evaluation.decision == .firstLaunch else { return }
        seedNewInstallSettings()
    }

    /// Settings whose initial value differs from what an
    /// existing install reads when nothing is stored.
    /// Existing installs never pass through here, so a
    /// missing value keeps its old meaning for them; a new
    /// install stores the same values a settings reset
    /// writes. The structured health / weather / Pomodoro
    /// states seed their own initial state, and the backup
    /// reminder counts from the install day while nothing
    /// has been backed up yet.
    private func seedNewInstallSettings() {
        let defaults = UserDefaults.standard
        AppSettings.seedNewInstallValues(defaults: defaults)
        HealthStepsStore.seedNewInstallInitial(
            defaults: defaults)
        WeatherTaskStore.seedNewInstallInitial(
            defaults: defaults)
        PomodoroStore.seedNewInstallInitial()
        if AppSettings.bool(
                .backupReminderEnabled, defaults: defaults),
           defaults.object(
                forKey: "pocketLink.backupReminder.enabledAt")
                == nil {
            defaults.set(
                Date().timeIntervalSince1970,
                forKey: "pocketLink.backupReminder.enabledAt")
        }
    }

    /// Adds the initial sites/tags that are missing (matched by
    /// URL / tag name). Nothing else is deleted or replaced.
    private func insertInitialData() {
        var data = CoreDatabase.loadLinkData()
        if data.categories.isEmpty {
            data.categories = ["勉強", "ゲーム", "ナレッジ"]
        }
        // Deletion-pending sites count as existing: adding
        // initial data must not resurrect a site the user is
        // in the middle of deleting.
        let existingURLs = Set(
            (data.items + data.deletionPendingItems).map {
                SameURLSiteGroup.key(for: $0) ?? $0.urlString
            })
        for item in LinkStore.defaults
        where !existingURLs.contains(
            SameURLSiteGroup.key(for: item) ?? item.urlString) {
            var copy = item
            copy.id = UUID()
            copy.deletionPendingAt = nil
            data.items.append(copy)
            for tag in copy.tagNames
            where !data.categories.contains(tag) {
                data.categories.append(tag)
            }
        }
        if data.displayOrder.isEmpty {
            data.displayOrder = ["すべて"] + data.categories + ["なし"]
        }
        CoreDatabase.saveLinkData(data)
    }
}
