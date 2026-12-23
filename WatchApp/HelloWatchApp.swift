import SwiftUI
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

    override init() {
        super.init()
        snapshot = WatchSharedStore.loadSnapshot()
        actedEntryIDs = Set(WatchSharedStore.loadActedEntries().keys)
        startedEntryIDs = Set(WatchSharedStore.loadStartedEntries().keys)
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

    func isStarted(_ entry: WatchEntry) -> Bool {
        entry.startedAt != nil || startedEntryIDs.contains(entry.id)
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
        let watchAction = WatchAction(id: UUID(),
                                      entryID: entry.id,
                                      action: action,
                                      createdAt: Date())
        if action == "start" {
            WatchSharedStore.markStarted(entryID: entry.id, at: watchAction.createdAt)
            startedEntryIDs.insert(entry.id)
        } else {
            WatchSharedStore.markActed(entryID: entry.id, at: watchAction.createdAt)
            actedEntryIDs.insert(entry.id)
        }
        WidgetCenter.shared.reloadAllTimelines()

        guard WCSession.isSupported(),
              let payload = WatchPayload.encodeAction(watchAction) else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        session.transferUserInfo(payload)
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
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
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension WatchStore: WCSessionDelegate {
    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in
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

struct WatchContentView: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        NavigationStack {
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
                } else if store.visibleEntries.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.green)
                        Text("残りはありません")
                            .font(.footnote)
                    }
                    .padding()
                } else {
                    List {
                        Section {
                            ForEach(store.visibleEntries) { entry in
                                NavigationLink {
                                    WatchEntryDetailView(entry: entry)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.title)
                                            .lineLimit(2)
                                        if store.isStarted(entry) {
                                            Text("開始中")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.teal)
                                        } else if let start = entry.startTimeText {
                                            Text(start)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        } else if !entry.tag.isEmpty {
                                            Text(entry.tag)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                        } header: {
                            Text("残り\(store.remainingCount)件")
                        }
                    }
                }
            }
            .navigationTitle("毎日ちょっとずつ")
            .onAppear {
                store.requestSnapshot()
            }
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
                Text(entry.title)
                    .font(.headline)
                if !entry.memo.isEmpty {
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
                    Label("今日はやらない", systemImage: "moon.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle(entry.tag.isEmpty ? "残り" : entry.tag)
    }
}
