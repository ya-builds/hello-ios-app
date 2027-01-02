import SwiftUI
import UIKit
import WatchConnectivity
import WidgetKit
import WatchKit

@main
struct HelloWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchBackgroundDelegate.self) private var backgroundDelegate
    @StateObject private var store = WatchStore()

    var body: some Scene {
        WindowGroup {
            WatchContentView()
                .environmentObject(store)
        }
    }
}

/// Completes WatchConnectivity background tasks. A complication-priority
/// transfer can wake the Watch app while it is not in the foreground; the
/// snapshot itself is handled by WatchStore's WCSession delegate, and the
/// system task must still be completed so the background budget is not
/// held open.
final class WatchBackgroundDelegate: NSObject, WKApplicationDelegate {
    private var pendingTasks: [WKRefreshBackgroundTask] = []

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        pendingTasks.append(contentsOf: backgroundTasks)
        completeTasksIfReady()
    }

    private func completeTasksIfReady(attempt: Int = 0) {
        let session = WCSession.default
        guard !WCSession.isSupported()
                || session.activationState == .activated && !session.hasContentPending
                || attempt >= 10 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.completeTasksIfReady(attempt: attempt + 1)
            }
            return
        }
        let tasks = pendingTasks
        pendingTasks.removeAll()
        tasks.forEach { $0.setTaskCompletedWithSnapshot(false) }
    }
}

/// Watch side of the sync. Displays the latest snapshot sent from the
/// iPhone and sends done/skip actions back. Actions are queued with
/// transferUserInfo so the system delivers them even when the iPhone
/// app is not running, and also sent as a message when reachable.
@MainActor
final class WatchStore: NSObject, ObservableObject {
    @Published private(set) var snapshot: WatchSnapshot?
    @Published private(set) var actedEntryIDs: Set<String> = []
    @Published private(set) var startedEntryIDs: Set<String> = []
    @Published private(set) var pausedEntryIDs: Set<String> = []
    /// The Watch app and complication share state only through
    /// the App Group; without it actions would not reach the
    /// complication, so they are not accepted at all.
    var isAppGroupAvailable: Bool {
        WatchSharedStore.isAppGroupAvailable
    }
    /// Actions tapped before the session finished activating.
    /// They are flushed on activation instead of being dropped.
    private var pendingPayloads: [[String: Any]] = []

    override init() {
        super.init()
        snapshot = WatchSharedStore.loadSnapshot()
        actedEntryIDs = Set(WatchSharedStore.loadActedEntries().keys)
        startedEntryIDs = Set(WatchSharedStore.loadStartedEntries().keys)
        pausedEntryIDs = Set(WatchSharedStore.loadPausedEntries().keys)
        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            if session.activationState != .activated {
                session.activate()
            }
        }
    }

    var visibleEntries: [WatchEntry] {
        guard let snapshot else { return [] }
        return snapshot.entries.filter { !actedEntryIDs.contains($0.id) }
    }

    var remainingCount: Int { visibleEntries.count }

    /// Task-only list for the task complication. The snapshot is
    /// already limited to the Watch display scope by the iPhone.
    var visibleTaskEntries: [WatchEntry] {
        visibleEntries.filter { $0.kind == "task" }
    }

    func entry(id: String) -> WatchEntry? {
        // Search the whole snapshot, not only visible entries, so a
        // detail screen does not vanish the moment done/skip hides
        // its entry locally.
        snapshot?.entries.first { $0.id == id }
    }

    var pomodoro: WatchPomodoroSnapshot? { snapshot?.pomodoro }

    /// Face ID lock setting from the iPhone: hide entry titles.
    var hideTitles: Bool { snapshot?.hideTitles ?? false }

    func displayTitle(for entry: WatchEntry) -> String {
        hideTitles ? (entry.kind == "task" ? "タスク" : "サイト") : entry.title
    }

    /// Sends a Pomodoro action to the iPhone. The local copy is
    /// updated optimistically so the Watch and its complication react
    /// immediately; the next iPhone snapshot is authoritative and
    /// replaces it. Delivery uses the same message + queued transfer
    /// pair as entry actions, and the iPhone drops duplicates by the
    /// action ID.
    func sendPomodoro(action: String) {
        guard isAppGroupAvailable else { return }
        guard var current = snapshot, let pomodoro = current.pomodoro else { return }
        let now = Date()
        var state = pomodoro.state.effective(at: now, settings: pomodoro.settings)
        let baseUpdatedAt = state.updatedAt
        switch action {
        case "startFocus":
            guard state.phase == .idle || state.phase == .awaitingFocus else { return }
            state.startFocus(settings: pomodoro.settings, at: now)
        case "startBreak":
            guard state.phase == .awaitingBreak else { return }
            state.startBreak(settings: pomodoro.settings, at: now)
        case "pause":
            guard state.phase.isRunningPhase, !state.isPaused else { return }
            state.pause(at: now)
        case "resume":
            guard state.phase.isRunningPhase, state.isPaused else { return }
            state.resume(at: now)
        case "end":
            guard state.phase != .idle else { return }
            state.end(at: now)
        default:
            return
        }
        current.pomodoro = WatchPomodoroSnapshot(state: state,
                                                 settings: pomodoro.settings)
        current.generatedAt = now
        snapshot = current
        WatchSharedStore.saveSnapshot(current)
        WidgetCenter.shared.reloadAllTimelines()

        let watchAction = WatchAction(id: UUID(),
                                      entryID: "pomodoro",
                                      action: action,
                                      createdAt: now,
                                      basePomodoroUpdatedAt: baseUpdatedAt)
        guard WCSession.isSupported(),
              let payload = WatchPayload.encodeAction(watchAction) else { return }
        deliver(payload: payload)
    }

    private func deliver(payload: [String: Any]) {
        let session = WCSession.default
        guard session.activationState == .activated else {
            pendingPayloads.append(payload)
            if session.activationState == .notActivated {
                session.activate()
            }
            return
        }
        session.transferUserInfo(payload)
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    func isStarted(_ entry: WatchEntry) -> Bool {
        if startedEntryIDs.contains(entry.id) { return true }
        if pausedEntryIDs.contains(entry.id) { return false }
        return entry.startedAt != nil
    }

    func requestSnapshot() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage([WatchPayload.requestSnapshotKey: true],
                            replyHandler: nil,
                            errorHandler: nil)
    }

    func send(action: String, for entry: WatchEntry) {
        guard isAppGroupAvailable else { return }
        // Titles hidden: no blind operations from the Watch.
        guard !hideTitles else { return }
        let watchAction = WatchAction(id: UUID(),
                                      entryID: entry.id,
                                      action: action,
                                      createdAt: Date())
        if action == "start" {
            WatchSharedStore.markStarted(entryID: entry.id, at: watchAction.createdAt)
            startedEntryIDs.insert(entry.id)
            pausedEntryIDs.remove(entry.id)
        } else if action == "pause" {
            // Pausing does not finish the task: the iPhone completes
            // this occurrence and creates a remaining task, which
            // arrives with the next snapshot. Keep the entry visible
            // meanwhile, just no longer shown as started.
            WatchSharedStore.markPaused(entryID: entry.id, at: watchAction.createdAt)
            startedEntryIDs.remove(entry.id)
            pausedEntryIDs.insert(entry.id)
        } else {
            WatchSharedStore.markActed(entryID: entry.id, at: watchAction.createdAt)
            actedEntryIDs.insert(entry.id)
        }
        WidgetCenter.shared.reloadAllTimelines()

        guard WCSession.isSupported(),
              let payload = WatchPayload.encodeAction(watchAction) else { return }
        deliver(payload: payload)
    }

    private func receive(payload: [String: Any]) {
        guard let received = WatchPayload.decodeSnapshot(payload) else { return }
        if let current = snapshot, received.generatedAt < current.generatedAt {
            return
        }
        snapshot = received
        WatchSharedStore.saveSnapshot(received)
        actedEntryIDs = Set(WatchSharedStore.loadActedEntries().keys)
        startedEntryIDs = Set(WatchSharedStore.loadStartedEntries().keys)
        pausedEntryIDs = Set(WatchSharedStore.loadPausedEntries().keys)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension WatchStore: WCSessionDelegate {
    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in
            let pending = self.pendingPayloads
            self.pendingPayloads.removeAll()
            pending.forEach { self.deliver(payload: $0) }
            self.requestSnapshot()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            self.receive(payload: message)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        Task { @MainActor in
            self.receive(payload: userInfo)
        }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in
            self.receive(payload: applicationContext)
        }
    }
}

enum WatchRoute: Hashable {
    case tasks
    case pomodoro
    case steps
    case dailyNote
    case entry(String)
}

struct WatchContentView: View {
    @EnvironmentObject private var store: WatchStore
    @State private var path: [WatchRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if !store.isAppGroupAvailable {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.title2)
                        Text("共有できません")
                            .font(.headline)
                        Text("Watch本体とコンプリケーションの共有エリアが使えないため、操作を受け付けません。")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                } else if store.snapshot == nil {
                    VStack(spacing: 8) {
                        Image(systemName: "iphone")
                            .font(.title2)
                        Text("iPhoneでアプリを開いてください")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                } else if store.visibleEntries.isEmpty {
                    List {
                        Section {
                            NavigationLink(value: WatchRoute.pomodoro) {
                                WatchPomodoroRow()
                            }
                            NavigationLink(value: WatchRoute.steps) {
                                WatchHealthStepsRow()
                            }
                            NavigationLink(value: WatchRoute.dailyNote) {
                                WatchDailyNoteRow()
                            }
                        }
                        Section {
                            Label("残りはありません", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                    }
                } else {
                    List {
                        Section {
                            NavigationLink(value: WatchRoute.pomodoro) {
                                WatchPomodoroRow()
                            }
                            NavigationLink(value: WatchRoute.steps) {
                                WatchHealthStepsRow()
                            }
                            NavigationLink(value: WatchRoute.dailyNote) {
                                WatchDailyNoteRow()
                            }
                        }
                        Section {
                            ForEach(store.visibleEntries) { entry in
                                NavigationLink(value: WatchRoute.entry(entry.id)) {
                                    WatchEntryRow(entry: entry)
                                }
                            }
                        } header: {
                            Text("残り\(store.remainingCount)件")
                        }
                    }
                }
            }
            .navigationTitle("毎日ちょっとずつ")
            .navigationDestination(for: WatchRoute.self) { route in
                switch route {
                case .tasks:
                    WatchTaskListView()
                case .pomodoro:
                    WatchPomodoroView()
                case .steps:
                    WatchHealthStepsView()
                case .dailyNote:
                    WatchDailyNoteView()
                case .entry(let id):
                    if let entry = store.entry(id: id) {
                        WatchEntryDetailView(entry: entry)
                    } else {
                        Label("残りはありません", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
            }
            .onOpenURL { url in
                guard url.scheme == "mainichi-chotto" else { return }
                switch url.host {
                case "tasks":
                    // Task complication: straight to the task-only list.
                    path = [.tasks]
                case "pomodoro":
                    path = [.pomodoro]
                case "steps":
                    path = [.steps]
                case "daily-note":
                    path = [.dailyNote]
                default:
                    path = []
                }
            }
            .onAppear {
                store.requestSnapshot()
            }
        }
    }
}

/// One row of the Watch list, shared by the full list and the
/// task-only list opened from the task complication.
struct WatchEntryRow: View {
    @EnvironmentObject private var store: WatchStore
    let entry: WatchEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(store.displayTitle(for: entry))
                .lineLimit(2)
                .surfaceTitleClipped()
            if store.isStarted(entry) {
                Text("開始中")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.teal)
            } else if let start = entry.startTimeText {
                Text(start)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if !store.hideTitles, !entry.tag.isEmpty {
                Text(entry.tag)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// Task-only list opened by tapping the task complication. The
/// normal Watch list still shows sites and tasks together.
struct WatchTaskListView: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        Group {
            if store.snapshot == nil {
                VStack(spacing: 8) {
                    Image(systemName: "iphone")
                        .font(.title2)
                    Text("iPhoneでアプリを開いてください")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                }
                .padding()
            } else if store.visibleTaskEntries.isEmpty {
                List {
                    Label("タスクはおしまい", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            } else {
                List {
                    Section {
                        ForEach(store.visibleTaskEntries) { entry in
                            NavigationLink(value: WatchRoute.entry(entry.id)) {
                                WatchEntryRow(entry: entry)
                            }
                        }
                    } header: {
                        Text("タスク残り\(store.visibleTaskEntries.count)件")
                    }
                }
            }
        }
        .navigationTitle("タスク")
        .onAppear {
            store.requestSnapshot()
        }
    }
}

struct WatchEntryDetailView: View {
    @EnvironmentObject private var store: WatchStore
    @Environment(\.dismiss) private var dismiss
    let entry: WatchEntry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(store.displayTitle(for: entry))
                    .surfaceTitleClipped()
                    .font(.headline)
                if !store.hideTitles, !entry.memo.isEmpty {
                    Text(entry.memo)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if store.isStarted(entry) {
                    Text("開始中")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.teal)
                } else if entry.startTimeText != nil || entry.estimateMinutes != nil {
                    Text([entry.startTimeText, entry.estimateMinutes.map { "目安\($0)分" }]
                        .compactMap { $0 }.joined(separator: "・"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if !store.hideTitles {
                if !store.isStarted(entry) {
                    Button {
                        store.send(action: "start", for: entry)
                    } label: {
                        Label("開始", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                } else if entry.kind == "task" {
                    Button {
                        store.send(action: "pause", for: entry)
                        dismiss()
                    } label: {
                        Label("一時停止", systemImage: "pause.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                }
                Button {
                    store.send(action: "done", for: entry)
                    dismiss()
                } label: {
                    Label("済み", systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                Button {
                    store.send(action: "skip", for: entry)
                    dismiss()
                } label: {
                    Label(SkipActionWording.title, systemImage: "moon.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle(store.hideTitles || entry.tag.isEmpty ? "残り" : entry.tag)
    }
}


/// One-line Pomodoro summary shown at the top of the Watch list.
struct WatchPomodoroRow: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let pomodoro = store.pomodoro {
                let state = pomodoro.state.effective(at: context.date, settings: pomodoro.settings)
                SurfaceTitlePriorityRow(spacing: 6) {
                    HStack(spacing: 6) {
                        TomatoIcon(size: 18)
                        Text(state.isPaused ? "\(state.phase.label)・停止中" : state.phase.label)
                            .lineLimit(1)
                            .surfaceTitleClipped()
                    }
                } trailing: {
                    WatchPomodoroTimeText(pomodoro: pomodoro, now: context.date)
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
            } else {
                HStack(spacing: 6) {
                    TomatoIcon(size: 18)
                    Text("ポモドーロ")
                    Spacer()
                    Text("同期待ち")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct WatchPomodoroTimeText: View {
    let pomodoro: WatchPomodoroSnapshot
    var now: Date = Date()

    var body: some View {
        let state = pomodoro.state.effective(at: now, settings: pomodoro.settings)
        if state.phase.isRunningPhase, !state.isPaused, let endsAt = state.endsAt {
            Text(timerInterval: now...max(now, endsAt), countsDown: true)
        } else if state.phase.isRunningPhase {
            Text(PomodoroStore.formatRemaining(state.remainingSeconds(at: now)))
        } else if state.phase == .idle {
            Text(PomodoroStore.formatRemaining(pomodoro.settings.focusMinutes * 60))
        } else {
            Text("0:00")
        }
    }
}

struct WatchPomodoroView: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if let pomodoro = store.pomodoro {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let state = pomodoro.state.effective(at: context.date, settings: pomodoro.settings)
                        VStack(spacing: 10) {
                            PomodoroTomatoLabel(
                                text: state.isPaused ? "\(state.phase.label)・停止中" : state.phase.label,
                                iconSize: 20)
                                .font(.headline)
                                .surfaceTitleClipped()
                            WatchPomodoroTimeText(pomodoro: pomodoro, now: context.date)
                                .font(.system(size: 40, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            if state.completedFocusCount > 0, state.phase != .idle {
                                Text("\(state.completedFocusCount)回終わり")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            actionButtons(for: state)
                        }
                    }
                } else {
                    TomatoIcon(size: 30)
                    Text("iPhoneでアプリを開くと同期します")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("ポモドーロ")
        .onAppear {
            store.requestSnapshot()
        }
    }

    @ViewBuilder
    private func actionButtons(for state: PomodoroState) -> some View {
        switch state.phase {
        case .idle:
            Button {
                store.sendPomodoro(action: "startFocus")
            } label: {
                Label("始める", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
        case .focus, .breakTime, .longBreak:
            if state.isPaused {
                Button {
                    store.sendPomodoro(action: "resume")
                } label: {
                    Label("再開", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
            } else {
                Button {
                    store.sendPomodoro(action: "pause")
                } label: {
                    Label("停止", systemImage: "pause.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.orange)
            }
            Button(role: .destructive) {
                store.sendPomodoro(action: "end")
            } label: {
                Label("終わる", systemImage: "stop.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        case .awaitingBreak:
            Button {
                store.sendPomodoro(action: "startBreak")
            } label: {
                Label("休憩する", systemImage: "cup.and.saucer.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            Button(role: .destructive) {
                store.sendPomodoro(action: "end")
            } label: {
                Label("終わる", systemImage: "stop.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        case .awaitingFocus:
            Button {
                store.sendPomodoro(action: "startFocus")
            } label: {
                Label("始める", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            Button(role: .destructive) {
                store.sendPomodoro(action: "end")
            } label: {
                Label("終わる", systemImage: "stop.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }
}

/// Steps row shown under Pomodoro in the Watch list. Display only:
/// the iPhone app reads HealthKit and publishes this copy, so the
/// Watch adds no HealthKit monitoring of its own.
struct WatchHealthStepsRow: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        let health = store.snapshot?.healthSteps
        let boundary = store.snapshot?.dayBoundaryMinutes ?? 0
        let isCurrent = health?.isCurrent(at: Date(), dayBoundaryMinutes: boundary) ?? false
        SurfaceTitlePriorityRow(spacing: 6) {
          HStack(spacing: 6) {
            Image(systemName: "figure.walk")
                .foregroundStyle(.green)
            Text(health?.periodTitle ?? "今日の歩数")
                .lineLimit(1)
                .surfaceTitleClipped()
          }
        } trailing: {
            if let health, health.enabled, isCurrent, let steps = health.steps {
                Text("\(steps.formatted())歩")
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .fixedSize()
            } else if health?.enabled == true, !isCurrent {
                Text("更新待ち")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            } else {
                Text("連携オフ")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

struct WatchHealthStepsView: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let health = store.snapshot?.healthSteps {
                    let boundary = store.snapshot?.dayBoundaryMinutes ?? 0
                    let isCurrent = health.isCurrent(at: Date(), dayBoundaryMinutes: boundary)
                    Image(systemName: health.achieved && isCurrent
                          ? "checkmark.circle.fill" : "figure.walk")
                        .font(.title2)
                        .foregroundStyle(.green)
                    Text(health.periodTitle)
                        .surfaceTitleClipped()
                        .font(.headline)
                    if !health.enabled {
                        Text("ヘルスケア連携はオフです")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                        Text("iPhoneの設定→動作→ヘルスケアでオンにできます")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else if !isCurrent {
                        Text("アプリを開いて更新")
                            .font(.footnote.weight(.semibold))
                            .multilineTextAlignment(.center)
                        Text("朝にiPhoneアプリを開くと、前日分も確認してポイントを付けます")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else if let steps = health.steps, let target = health.target {
                        Text("\(steps.formatted())歩")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        ProgressView(value: min(1, Double(steps) / Double(max(target, 1))))
                            .tint(.green)
                        if health.achieved {
                            Text("目標\(target.formatted())歩・達成済み")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.green)
                                .multilineTextAlignment(.center)
                        } else if let remaining = health.remainingSteps {
                            Text("目標\(target.formatted())歩・あと\(remaining.formatted())歩")
                                .font(.footnote)
                                .multilineTextAlignment(.center)
                        }
                        Text("\(health.updatedAt.formatted(date: .omitted, time: .shortened))更新")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("歩数を取得できません")
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                    }
                } else {
                    Image(systemName: "figure.walk")
                        .font(.title2)
                        .foregroundStyle(.green)
                    Text("iPhoneでアプリを開くと同期します")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("歩数")
        .onAppear {
            store.requestSnapshot()
        }
    }
}


/// Daily-note row under the steps row. Display only: the note is
/// written on the iPhone and published in the snapshot.
struct WatchDailyNoteRow: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        let note = store.snapshot?.dailyNote
        let boundary = store.snapshot?.dayBoundaryMinutes ?? 0
        let current = note?.isCurrent(at: Date(), dayBoundaryMinutes: boundary) == true
            ? note : nil
        HStack(spacing: 6) {
            if !store.hideTitles,
               let data = current?.photoData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 28, height: 28)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            } else {
                Image(systemName: "text.bubble")
                    .foregroundStyle(.pink)
                    .frame(width: 28, height: 28)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("今日の一言")
                    .surfaceTitleClipped()
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(store.hideTitles
                     ? (current?.isEmpty ?? true ? "まだありません" : "今日の一言があります")
                     : (current.map { $0.memo.isEmpty ? "今日の写真" : $0.memo }
                        ?? "タップして見る"))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }
}

struct WatchDailyNoteView: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                let note = store.snapshot?.dailyNote
                let boundary = store.snapshot?.dayBoundaryMinutes ?? 0
                let current = note?.isCurrent(at: Date(), dayBoundaryMinutes: boundary) == true
                    ? note : nil
                if store.hideTitles {
                    Image(systemName: "lock.fill")
                        .font(.title2)
                        .foregroundStyle(.pink)
                    Text(current?.isEmpty ?? true
                         ? "今日の一言はまだありません" : "今日の一言があります")
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                } else if let current, !current.isEmpty {
                    if let data = current.photoData, let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 120)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityLabel("今日の写真")
                    }
                    if !current.memo.isEmpty {
                        Text(current.memo)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                    }
                } else {
                    Image(systemName: "text.bubble")
                        .font(.title2)
                        .foregroundStyle(.pink)
                    Text("今日の一言はまだありません")
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Text("iPhoneの一覧の上から一言や写真を残せます")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("今日の一言")
        .onAppear {
            store.requestSnapshot()
        }
    }
}
