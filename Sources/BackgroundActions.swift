import Foundation
import Network
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import WebKit
import WidgetKit

// MARK: - Site check marks (shared by the screen and background checks)

/// A per-site "checking now" mark with its start time, stored in
/// UserDefaults so the foreground screen and a background Shortcut
/// action share it and never check the same site twice at once.
/// A mark older than 60 seconds is stale (its check was cut off)
/// and is ignored and cleaned up, so a site can never stay marked
/// forever.
enum SiteCheckMarkStore {
    private static let key = "pocketLink.siteCheckMarks.v1"
    private static let lock = NSLock()
    /// Marks claimed by this process carry this
    /// prefix. A fresh mark from another process
    /// (a background Shortcut action) is real
    /// work this process cannot see in the common
    /// activity centre, so it is never recovered
    /// away here; only this process's own orphan
    /// is.
    private static let processTokenPrefix =
        UUID().uuidString + ":"
    static let staleInterval: TimeInterval = 60

    private struct Mark: Codable {
        var startedAt: Double
        var token: String
    }

    private static func loadLocked() -> [String: Mark] {
        if let marks = StoredJSON.load(
            [String: Mark].self, key: key,
            defaults: .standard) {
            return marks
        }
        // Older form: start time alone. Read as a
        // mark with no token; nothing converts it
        // until it is released or goes stale.
        let old = StoredJSON.load(
            [String: Double].self, key: key,
            defaults: .standard) ?? [:]
        return old.mapValues {
            Mark(startedAt: $0, token: "")
        }
    }

    private static func saveLocked(
        _ marks: [String: Mark]
    ) {
        StoredJSON.save(marks, key: key, defaults: .standard)
    }

    /// Claims the site for checking, returning the
    /// claim token, or nil when a fresh mark
    /// already exists. Release takes the token,
    /// so an entrance that released its mark when
    /// site access finished cannot later remove a
    /// newer entrance's mark.
    static func claimToken(
        _ id: UUID, now: Date = Date()
    ) -> String? {
        lock.lock()
        defer { lock.unlock() }
        var marks = loadLocked()
        let cutoff = now.timeIntervalSince1970 - staleInterval
        marks = marks.filter { $0.value.startedAt > cutoff }
        if marks[id.uuidString] != nil {
            saveLocked(marks)
            return nil
        }
        let token = processTokenPrefix
            + UUID().uuidString
        marks[id.uuidString] = Mark(
            startedAt: now.timeIntervalSince1970,
            token: token)
        saveLocked(marks)
        return token
    }

    @discardableResult
    static func claim(_ id: UUID, now: Date = Date()) -> Bool {
        claimToken(id, now: now) != nil
    }

    static func release(_ id: UUID, token: String?) {
        guard let token else { return }
        lock.lock()
        defer { lock.unlock() }
        var marks = loadLocked()
        if marks[id.uuidString]?.token == token {
            marks[id.uuidString] = nil
            saveLocked(marks)
        }
    }

    static func release(_ id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        var marks = loadLocked()
        marks[id.uuidString] = nil
        saveLocked(marks)
    }

    /// Drops stale marks. Called when the app opens.
    static func pruneStale(now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        let cutoff = now.timeIntervalSince1970 - staleInterval
        let marks = loadLocked().filter {
            $0.value.startedAt > cutoff
        }
        saveLocked(marks)
    }

    /// Claims the site, recovering a mark whose
    /// work is no longer registered anywhere.
    /// Every entrance that can hold a mark now
    /// registers its work in
    /// `SiteUpdateActivityCenter` before claiming,
    /// so a fresh mark with no other preparing or
    /// running work for the site is an orphan left
    /// by a finished or cut-off unit, not work
    /// still moving. Only that orphan is cleared;
    /// a mark held by registered work stands and
    /// the claim fails as before.
    static func claimTokenRecoveringOrphan(
        _ id: UUID, hasRegisteredWork: Bool
    ) -> String? {
        if let token = claimToken(id) {
            return token
        }
        guard !hasRegisteredWork else { return nil }
        lock.lock()
        let heldToken = loadLocked()[id.uuidString]?.token
        lock.unlock()
        guard heldToken?.hasPrefix(
            processTokenPrefix) == true
        else { return nil }
        release(id)
        PageDiagnostic.record(
            "更新開始 残った今使っています印を自己回復")
        return claimToken(id)
    }
}

// MARK: - Common site-update activity

/// Which entrance a site-update unit came from.
/// The kind decides visibility and stopping
/// scope; it never decides fetch conditions,
/// prefetch counts or display method.
enum SiteUpdateWorkKind: Equatable {
    case individual
    case bulk
    case automaticBulk
    case display
    case background
}

/// Where one registered update unit stands.
/// `queued` is a bulk target waiting its turn
/// (clock mark), `priorityQueued` is the novel
/// screen's user-operated update waiting at the
/// head of the queue (spinner, because the user
/// pressed update and it is already accepted),
/// `preparing` is a display-entrance check that
/// has not fetched yet, and `running` is a unit
/// whose check / walk / prefetch is moving.
/// Extraction-only waiting is deliberately not a
/// stage: it keeps no spinner and stopping an
/// update never stops extraction.
enum SiteUpdateWorkStage: Equatable {
    case queued
    case priorityQueued
    case preparing
    case running
}

/// What one running update unit is doing right
/// now, for the thermal diagnostic. Written only
/// from the shared processes every entrance
/// passes through (the novel update check, the
/// walk, prefetch, the ordinary site check), so
/// no entrance keeps its own record of it.
enum SiteUpdateActivity: Equatable {
    case updateCheck
    case contentsResolution
    case readingPositionWalk
    case prefetch

    var label: String {
        switch self {
        case .updateCheck: return "更新確認"
        case .contentsResolution: return "目次解決"
        case .readingPositionWalk:
            return "続き位置を辿る"
        case .prefetch: return "先取り"
        }
    }
}

struct SiteUpdateWork: Equatable {
    var id: UUID
    var siteID: UUID
    var kind: SiteUpdateWorkKind
    var stage: SiteUpdateWorkStage
    var hostKey: String
    var visibleInList: Bool
    var startedAt: Date
}

/// The one registered state every site-update
/// entrance shares: individual, bulk, automatic
/// Wi-Fi bulk, display entrance and background.
/// List spinner / clock mark, the failure
/// screen's updating line, 「更新中です」,
/// duplicate-start judgement and stopping all
/// derive from these works instead of each
/// entrance keeping its own flag. Result ledgers
/// in the list owner remain only for counting a
/// finished unit's result; they no longer decide
/// whether work is moving. Background work is
/// registered so a pressed update can tell it is
/// moving and an orphaned site mark can be told
/// from a held one, but it stays invisible and
/// unstoppable from the list, as before.
@MainActor
final class SiteUpdateActivityCenter:
    ObservableObject {
    static let shared = SiteUpdateActivityCenter()

    @Published private(set) var works:
        [UUID: SiteUpdateWork] = [:]
    private var cancelHandlers:
        [UUID: () -> Void] = [:]
    /// The current activity of each work and when
    /// it began, held apart from the published
    /// works so noting an activity never redraws
    /// the list. Read only by the thermal
    /// diagnostic.
    private var activities:
        [UUID: (activity: SiteUpdateActivity,
                startedAt: Date)] = [:]

    /// Notes what the running work for this site
    /// is doing now. The same site never has two
    /// moving works at once (every entrance
    /// judges that before starting), so the site
    /// names the work. A repeated note of the
    /// same activity keeps its first start, so
    /// the seconds are the activity's own.
    func noteActivity(
        siteID: UUID,
        activity: SiteUpdateActivity
    ) {
        guard let work = movingWork(for: siteID)
        else { return }
        if activities[work.id]?.activity
            != activity {
            activities[work.id] =
                (activity, Date())
        }
    }

    /// One work's activity label and the seconds
    /// since that activity began, for the thermal
    /// diagnostic. A work whose shared process
    /// has not noted anything yet (a display
    /// check still preparing, an ordinary check
    /// before its fetch) reads 不明, counted from
    /// the work's registration.
    func activitySnapshot(
        for work: SiteUpdateWork, now: Date
    ) -> (label: String, seconds: Int) {
        if let noted = activities[work.id] {
            return (
                noted.activity.label,
                max(0, Int(now.timeIntervalSince(
                    noted.startedAt))))
        }
        return (
            "不明",
            max(0, Int(now.timeIntervalSince(
                work.startedAt))))
    }

    private init() {}

    @discardableResult
    func begin(
        siteID: UUID,
        kind: SiteUpdateWorkKind,
        stage: SiteUpdateWorkStage,
        hostKey: String,
        visibleInList: Bool
    ) -> UUID {
        let id = UUID()
        works[id] = SiteUpdateWork(
            id: id, siteID: siteID, kind: kind,
            stage: stage, hostKey: hostKey,
            visibleInList: visibleInList,
            startedAt: Date())
        return id
    }

    /// Registers a whole bulk queue in one
    /// published change, so a few hundred queued
    /// targets do not redraw observers per site.
    func beginMany(
        _ specs: [(
            siteID: UUID, kind: SiteUpdateWorkKind,
            stage: SiteUpdateWorkStage,
            hostKey: String, visibleInList: Bool
        )]
    ) -> [UUID] {
        var ids: [UUID] = []
        var next = works
        for spec in specs {
            let id = UUID()
            ids.append(id)
            next[id] = SiteUpdateWork(
                id: id, siteID: spec.siteID,
                kind: spec.kind, stage: spec.stage,
                hostKey: spec.hostKey,
                visibleInList: spec.visibleInList,
                startedAt: Date())
        }
        works = next
        return ids
    }

    func transition(
        _ id: UUID,
        stage: SiteUpdateWorkStage,
        visibleInList: Bool? = nil
    ) {
        guard var work = works[id] else { return }
        work.stage = stage
        if let visibleInList {
            work.visibleInList = visibleInList
        }
        works[id] = work
    }

    func finish(_ id: UUID) {
        guard works.removeValue(forKey: id) != nil
        else { return }
        cancelHandlers[id] = nil
        activities[id] = nil
        SiteUpdateEpisodeProgressCenter.shared
            .clear(workID: id)
    }

    func finishMany(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        var next = works
        for id in ids {
            next[id] = nil
            cancelHandlers[id] = nil
            activities[id] = nil
            SiteUpdateEpisodeProgressCenter.shared
                .clear(workID: id)
        }
        works = next
    }

    func setCancelHandler(
        _ id: UUID, handler: @escaping () -> Void
    ) {
        guard works[id] != nil else { return }
        cancelHandlers[id] = handler
    }

    /// Stops one registered unit's fetching work.
    /// The work itself finishes when its task
    /// unwinds, so a same-site press in between
    /// still sees it as updating instead of
    /// starting a second fetch beside the one
    /// being stopped.
    func cancel(_ id: UUID) {
        cancelHandlers[id]?()
    }

    func works(for siteID: UUID) -> [SiteUpdateWork] {
        works.values.filter { $0.siteID == siteID }
    }

    func work(
        for siteID: UUID,
        stages: Set<SiteUpdateWorkStage>
    ) -> SiteUpdateWork? {
        works.values.first {
            $0.siteID == siteID
                && stages.contains($0.stage)
        }
    }

    /// A unit actually moving for this site,
    /// including a display check that has not
    /// fetched yet and hidden background work.
    func movingWork(
        for siteID: UUID
    ) -> SiteUpdateWork? {
        work(for: siteID, stages: [.preparing, .running])
    }

    func hasOtherMovingWork(
        for siteID: UUID, excluding workID: UUID?
    ) -> Bool {
        works.values.contains {
            $0.siteID == siteID
                && $0.id != workID
                && ($0.stage == .preparing
                    || $0.stage == .running)
        }
    }

    func priorityQueuedWork(
        for siteID: UUID
    ) -> SiteUpdateWork? {
        work(for: siteID, stages: [.priorityQueued])
    }

    var hasPriorityQueuedWork: Bool {
        works.values.contains {
            $0.stage == .priorityQueued
        }
    }

    /// Priority waits in the order they were
    /// pressed, so the head of the queue is the
    /// first user operation still waiting.
    var priorityQueuedWorks: [SiteUpdateWork] {
        works.values
            .filter { $0.stage == .priorityQueued }
            .sorted { $0.startedAt < $1.startedAt }
    }

    func work(id: UUID) -> SiteUpdateWork? {
        works[id]
    }

    /// Screen-side works the list can present or
    /// stop: every non-background unit, queued
    /// bulk targets included. Background work is
    /// registered for judgement only.
    var screenWorks: [SiteUpdateWork] {
        works.values.filter { $0.kind != .background }
    }

    /// Stage counts of every registered work,
    /// for the diagnostic record only: how many
    /// units sit in each stage at the moment a
    /// bulk run ends or the scroll measurement
    /// is copied. Counts only, no site name or
    /// URL.
    var diagnosticStageCountsText: String {
        func count(_ stage: SiteUpdateWorkStage)
            -> Int
        {
            works.values.filter {
                $0.stage == stage
            }.count
        }
        return "順番待ち\(count(.queued))"
            + "・優先待ち\(count(.priorityQueued))"
            + "・準備中\(count(.preparing))"
            + "・実行中\(count(.running))"
    }

    /// What is still left when a bulk run ends,
    /// for the diagnostic record only: the
    /// registered works by stage and the
    /// extraction queue's pending count. The
    /// checking-site count lives with the list
    /// owner, so its line adds that itself.
    var diagnosticResidualText: String {
        "残り更新作業=\(works.count)"
            + "（\(diagnosticStageCountsText)）"
            + " 残り抽出待ち="
            + "\(NovelExtractionQueueStore.pendingCounts.current)"
    }

    /// Work the list presents as updating: a
    /// running visible unit or the accepted
    /// priority wait. A display check still
    /// preparing (nothing fetched yet) and
    /// background work never show.
    func visibleUpdatingWork(
        for siteID: UUID
    ) -> SiteUpdateWork? {
        works.values.first {
            $0.siteID == siteID
                && $0.visibleInList
                && ($0.stage == .running
                    || $0.stage == .priorityQueued)
        }
    }

    func queuedWork(
        for siteID: UUID
    ) -> SiteUpdateWork? {
        work(for: siteID, stages: [.queued])
    }

    /// Whether any screen-side update is moving
    /// or accepted and waiting. Background work
    /// alone does not hold list rebuilds or block
    /// a bulk start, exactly as before.
    var hasScreenWork: Bool {
        works.values.contains {
            $0.kind != .background
                && ($0.visibleInList
                    || $0.stage == .queued
                    || $0.stage == .priorityQueued)
        }
    }
}

/// Records one diagnostic line when the device's
/// thermal state changes while an update or
/// extraction is moving: the state before and
/// after, how much is running and queued, and
/// each running work's domain, entrance, current
/// activity and the seconds since that activity
/// began. One change is one record (one line,
/// the works joined into it), kept by
/// `PageDiagnostic`'s newest-of-a-kind rule so
/// the per-site lines around it cannot push it
/// out.
///
/// This only records. It never lowers the
/// parallelism or stops work when the device
/// gets hot; whether to do that is decided from
/// these records first. Parallelism stays the
/// per-entrance cap it has always been, so the
/// running count here can pass that cap when
/// entrances overlap — that alone is not a
/// fault, and the entrance on each work is what
/// tells the overlap apart.
///
/// Recording follows the overall
/// 「診断を記録する」 switch through
/// `PageDiagnostic.record`, the same as every
/// other site / saved-page line. No site name
/// or URL is recorded; the domain is, because
/// the per-domain serialisation is part of what
/// the record is for.
@MainActor
final class ThermalDiagnosticMonitor {
    static let shared = ThermalDiagnosticMonitor()

    private var observer: NSObjectProtocol?
    private var lastState =
        ProcessInfo.processInfo.thermalState

    private init() {}

    /// Idempotent: the app delegate starts it at
    /// launch, and a background entrance starts
    /// it again in case its process never went
    /// through the delegate.
    func start() {
        guard observer == nil else { return }
        lastState = ProcessInfo.processInfo.thermalState
        observer = NotificationCenter.default
            .addObserver(
                forName: ProcessInfo
                    .thermalStateDidChangeNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.stateDidChange()
                }
            }
    }

    private func stateDidChange() {
        let newState =
            ProcessInfo.processInfo.thermalState
        let oldState = lastState
        // The previous state moves even when this
        // change is not recorded (nothing moving,
        // or recording off), so the next recorded
        // change never names a stale 変化前.
        lastState = newState
        guard newState != oldState else { return }

        let center = SiteUpdateActivityCenter.shared
        let works = Array(center.works.values)
        let extraction =
            NovelExtractionQueueStore.activityCounts
        // Only a change while an update or an
        // extraction is moving is recorded.
        guard !works.isEmpty
            || extraction.running
                + extraction.waiting > 0
        else { return }

        // A display check still preparing counts
        // as running, the same judgement as
        // `movingWork`; queued bulk targets and
        // the novel screen's priority wait are
        // the waiting side.
        let running = works.filter {
            $0.stage == .running
                || $0.stage == .preparing
        }
        let queued = works.filter {
            $0.stage == .queued
                || $0.stage == .priorityQueued
        }
        let now = Date()
        var line = "熱状態 \(label(oldState))"
            + "→\(label(newState))"
            + " 実行中=\(running.count)"
            + " 順番待ち=\(queued.count)"
            + " 通信中="
            + "\(NetworkActivityCenter.shared.activeCount)"
            + " 抽出中=\(extraction.running)"
            + " 抽出待ち=\(extraction.waiting)"
        for work in running.sorted(by: {
            $0.startedAt < $1.startedAt
        }) {
            let activity = center.activitySnapshot(
                for: work, now: now)
            line += " / \(work.hostKey)"
                + " 入口=\(entranceLabel(work.kind))"
                + " 内容=\(activity.label)"
                + " 内容開始から=\(activity.seconds)秒"
        }
        PageDiagnostic.record(line)
    }

    private func label(
        _ state: ProcessInfo.ThermalState
    ) -> String {
        switch state {
        case .nominal: return "通常(nominal)"
        case .fair: return "やや熱い(fair)"
        case .serious: return "熱い(serious)"
        case .critical: return "かなり熱い(critical)"
        @unknown default: return "不明"
        }
    }

    private func entranceLabel(
        _ kind: SiteUpdateWorkKind
    ) -> String {
        switch kind {
        case .bulk: return "一括"
        case .automaticBulk: return "自動一括"
        case .individual: return "個別"
        case .display: return "表示"
        case .background: return "裏"
        }
    }
}

/// Records when the main actor could not
/// process anything for 2 seconds or more,
/// with the last work section entered before
/// it (辿り / 判定 / 保存 / 再計算), so the
/// next freeze names the section it stopped
/// in instead of leaving only the saves
/// before it. A background timer asks the
/// main queue for a heartbeat every half
/// second; a heartbeat that does not land
/// for 2 seconds while the app is active is
/// one record, once per stall. This only
/// records: it never stops, lowers or
/// reorders any work, and recording follows
/// the overall 「診断を記録する」 switch
/// through `PageDiagnostic.record`. No site
/// name, host or URL is recorded. The
/// section is the last one entered, which
/// under parallel work is an approximation,
/// not proof of the exact line.
enum MainStallDiagnostic {
    private static let lock = NSLock()
    private static var timer: DispatchSourceTimer?
    private static var observers:
        [NSObjectProtocol] = []
    private static var isActive = true
    private static var lastHeartbeat = Date()
    private static var recordedThisStall = false
    private static var lastSection = "なし"
    private static var lastSectionAt = Date()

    /// Idempotent: the app delegate starts it
    /// at launch.
    static func start() {
        lock.lock()
        guard timer == nil else {
            lock.unlock()
            return
        }
        lastHeartbeat = Date()
        let source = DispatchSource.makeTimerSource(
            queue: DispatchQueue.global(
                qos: .utility))
        source.schedule(
            deadline: .now() + 0.5,
            repeating: 0.5)
        source.setEventHandler { tick() }
        timer = source
        lock.unlock()
        source.resume()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(
                forName: UIApplication
                    .didBecomeActiveNotification,
                object: nil, queue: nil
            ) { _ in
                lock.lock()
                isActive = true
                lastHeartbeat = Date()
                recordedThisStall = false
                lock.unlock()
            },
            center.addObserver(
                forName: UIApplication
                    .willResignActiveNotification,
                object: nil, queue: nil
            ) { _ in
                lock.lock()
                isActive = false
                lock.unlock()
            }
        ]
    }

    /// Names the work section being entered.
    /// Cheap enough to call per walk step and
    /// per judgement / save / recount: one
    /// lock and two assignments, nothing
    /// recorded here.
    static func note(_ section: String) {
        lock.lock()
        lastSection = section
        lastSectionAt = Date()
        lock.unlock()
    }

    private static func tick() {
        DispatchQueue.main.async {
            lock.lock()
            lastHeartbeat = Date()
            recordedThisStall = false
            lock.unlock()
        }
        lock.lock()
        let stalledFor = Date()
            .timeIntervalSince(lastHeartbeat)
        let shouldRecord = isActive
            && stalledFor >= 2
            && !recordedThisStall
        if shouldRecord {
            recordedThisStall = true
        }
        let section = lastSection
        let sectionAge = Date()
            .timeIntervalSince(lastSectionAt)
        lock.unlock()
        guard shouldRecord else { return }
        PageDiagnostic.record(
            "画面停止"
                + " 約\(Int(stalledFor))秒以上"
                + " 直前区切り=\(section)"
                + " 区切り開始から約"
                + "\(Int(sectionAge))秒")
    }
}

/// The last episode whose acquisition completed
/// in the update now moving for a site, for the
/// failure screen's one updating line: episodes
/// actually fetched in that update, in completion
/// order, the line's number replaced each time
/// and never accumulated. It is not the furthest
/// saved episode, and it clears when the work
/// that fetched it ends. Held apart from the
/// activity centre so one fetched episode
/// redraws only the failure line, not the list.
@MainActor
final class SiteUpdateEpisodeProgressCenter:
    ObservableObject {
    static let shared =
        SiteUpdateEpisodeProgressCenter()

    @Published private(set)
        var completedEpisodeBySite: [UUID: Int] = [:]
    private var workIDBySite: [UUID: UUID] = [:]

    private init() {}

    func noteCompletedEpisode(
        siteID: UUID, episode: Int
    ) {
        guard episode >= 1,
              let work = SiteUpdateActivityCenter
                .shared.visibleUpdatingWork(
                    for: siteID),
              work.stage == .running
        else { return }
        workIDBySite[siteID] = work.id
        completedEpisodeBySite[siteID] = episode
    }

    func clear(workID: UUID) {
        for (siteID, heldWorkID) in workIDBySite
        where heldWorkID == workID {
            workIDBySite[siteID] = nil
            completedEpisodeBySite[siteID] = nil
        }
    }
}

// MARK: - Background site check (サイトを全更新する（裏）)

enum BackgroundSiteCheckOrder: String {
    case oldestChecked
    case newestChecked
    case registered
}

/// Checks sites without opening the app. A background App Intent is
/// cut off after roughly 30 seconds, so this checks in parallel,
/// saves each result as it lands, and stops starting new checks
/// before the limit; calling it again continues with the sites
/// that are still old enough to be targets.
/// Thread-safe first-check timestamp for the
/// batch preparation diagnostic.
final class FirstCheckStartBox: @unchecked Sendable {
    private let lock = NSLock()
    private var first: Date?
    func mark() {
        lock.lock()
        defer { lock.unlock() }
        if first == nil { first = Date() }
    }
    func seconds(from start: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let first else { return "-" }
        return String(
            format: "%.1f", first.timeIntervalSince(start))
    }
}

enum BackgroundSiteChecker {
    /// When the last background check of a site failed, so a dead
    /// site does not stay at the front of the queue forever. Only
    /// used for target/ordering decisions, never shown.
    private static let failureKey = "pocketLink.backgroundCheckFailures.v1"
    private static let failureLock = NSLock()
    /// Batch parameters from the timeout table (画面/バッチ).
    private static var parameters: UpdateParameters {
        TimeoutSettingsStore.parameters(for: .batch)
    }
    private static var perSiteTimeout: TimeInterval {
        TimeInterval(parameters.updateCheckSeconds)
    }

    static func run(tag: String?, minAgeHours: Int,
                    order: BackgroundSiteCheckOrder) async {
        // The overall limit counts from the
        // call itself: preparation is inside it,
        // never before it.
        let runStartedAt = Date()
        let deadline = runStartedAt.addingTimeInterval(
            TimeInterval(parameters.overallSeconds))
        let diagnostic = BackgroundDiagnosticRun(
            entrance: "サイト全更新")
        // First site check start, for the end
        // diagnostic's preparation breakdown: how
        // long the run spent before any site's
        // check (and its communication) began.
        let firstCheckBox = FirstCheckStartBox()
        SiteCheckMarkStore.pruneStale()
        // Fetched-but-unfinished extraction resumes
        // here too; nothing else is scanned.
        // Shared sites are not imported in the
        // background: they join when the app opens.
        await MainActor.run {
            NovelExtractionQueue.shared.start()
            // A background entrance may run in a
            // process the app delegate never
            // launched; the thermal diagnostic
            // starts here too (idempotent).
            ThermalDiagnosticMonitor.shared.start()
        }
        let now = runStartedAt
        diagnostic.stageStart("準備-対象選定")
        let defaults = UserDefaults.standard
        let globalTiming = CheckTiming(
            rawValue: AppSettings.string(.checkTiming, defaults: defaults)
        ) ?? .always
        // One load for both the targets and the
        // same-URL groups: preparation must not
        // read the whole registration data twice.
        let linkData = CoreDatabase.loadLinkData()
        let items = linkData.hasData
            ? linkData.items : LinkStore.defaults
        // Same-URL registrations share saved pages, so the
        // strictest fetch condition of the group governs
        // Wi-Fi skipping and prefetch here too. Archived
        // and deletion-pending registrations still count.
        let allRegistrations = linkData.hasData
            ? linkData.items + linkData.deletionPendingItems
            : items
        // The bulk judgement, grouping every
        // registration by URL key once: the
        // per-item form scans all registrations
        // per target, which made preparation
        // grow with the square of the count.
        let effectiveTimings = SameURLSiteGroup
            .effectiveTimings(
                for: items, in: allRegistrations,
                global: globalTiming)
        func effectiveTiming(_ item: LinkItem) -> CheckTiming {
            effectiveTimings[item.id]
                ?? SameURLSiteGroup.ownTiming(
                    of: item, global: globalTiming)
        }
        let failures = loadFailures()
        let minAge = TimeInterval(max(0, minAgeHours)) * 3600

        func effectiveCheckedAt(_ item: LinkItem) -> Date {
            max(item.lastCheckedAt ?? .distantPast,
                failures[item.id.uuidString].map { Date(timeIntervalSince1970: $0) }
                    ?? .distantPast)
        }

        let novelAutoUpdateIntervals: [String: Int] = {
            guard let settings = StoredJSON.load(
                NovelSettings.self,
                key: AppSettings.key(.novelSettings),
                defaults: defaults),
                  settings.enabled else { return [:] }
            var result: [String: Int] = [:]
            for domain in settings.domains {
                result[domain.lowercased()] =
                    (settings.domainSettings[domain.lowercased()]
                        ?? NovelDomainSettings())
                        .autoUpdateIntervalMinutes
            }
            return result
        }()
        var targets = items.filter { item in
            guard item.isArchived != true, !item.isUpdateExcludedSite,
                  item.url != nil else { return false }
            if let tag, !tag.isEmpty, tag != "すべて" {
                if tag == "なし" {
                    guard item.tagNames.isEmpty else { return false }
                } else {
                    guard item.tagNames.contains(tag) else { return false }
                }
            }
            // A novel domain set to 更新しない is never
            // auto-updated, in batch either. With an interval,
            // batch uses the shortcut's minAge parameter as-is
            // (no combining with the domain interval).
            if let host = item.url?.host?.lowercased(),
               novelAutoUpdateIntervals[host] == 0 {
                return false
            }
            return now.timeIntervalSince(effectiveCheckedAt(item)) >= minAge
        }
        switch order {
        case .oldestChecked:
            targets.sort { effectiveCheckedAt($0) < effectiveCheckedAt($1) }
        case .newestChecked:
            targets.sort { effectiveCheckedAt($0) > effectiveCheckedAt($1) }
        case .registered:
            break
        }
        // Wi-Fi-only sites are skipped silently when not on Wi-Fi;
        // no confirmation dialog can be shown while locked.
        // Saved-page pending entries due on Wi-Fi need the
        // same judgement even when no site is a target.
        let needsWiFiJudgement = targets.contains {
            effectiveTiming($0) == .wifiOnly
        } || SavedPagePendingStore.all().contains {
            $0.timing == .wifiOnly
        }
        let isWiFi = needsWiFiJudgement ? await currentIsWiFi() : false
        var wifiSkippedCount = 0
        if needsWiFiJudgement, !isWiFi {
            let beforeCount = targets.count
            targets.removeAll { effectiveTiming($0) == .wifiOnly }
            wifiSkippedCount = beforeCount - targets.count
            if wifiSkippedCount > 0 {
                diagnostic.skip(
                    stage: "Wi-Fi判定", reason: "Wi-Fiでない",
                    counts: "見送り=\(wifiSkippedCount)")
            }
        }
        // The shared bulk-update target order,
        // the same as the screen's: unrecorded
        // (not done yet, so the oldest of all)
        // first, then page-increase date oldest
        // first. The order chosen above
        // (oldest / newest checked, registered)
        // is the secondary order between equal
        // dates and among the unrecorded.
        targets = LinkItem.orderedForBulkUpdate(targets)
        diagnostic.stageEnd("準備-対象選定")
        diagnostic.stage(
            "対象選定",
            result: targets.isEmpty ? "対象0" : "成功",
            counts: "対象=\(targets.count) Wi-Fi見送り=\(wifiSkippedCount)")

        PageDiagnostic.record(
            "一括開始 種別=裏全更新 機会=裏処理 対象=\(targets.count)")
        guard !targets.isEmpty else {
            // The residual counts live on the
            // main actor; this run does not.
            let residualText = await MainActor.run {
                SiteUpdateActivityCenter.shared
                    .diagnosticResidualText
            }
            PageDiagnostic.record(
                "一括終了 種別=裏全更新 機会=裏処理 対象=0"
                    + " 新規保存ページ=0 "
                    + residualText)
            // No site to check, but queued saved pages due
            // at this update opportunity are still fetched.
            await BackgroundDiagnosticRun.$current
                .withValue(diagnostic) {
                    await SavedPagePendingProcessor.process(
                        opportunity: .background(isWiFi: isWiFi),
                        mode: .batch, deadline: deadline, tag: tag,
                        diagnostic: diagnostic)
                }
            diagnostic.finish(
                counts: "対象=0 Wi-Fi見送り=\(wifiSkippedCount)",
                deadline: deadline)
            return
        }
        // Prefetch eligibility by the same
        // fetch-condition judgement as before,
        // judged per site when its unit starts:
        // no preparation for targets this call
        // never reaches.
        func prefetchEligible(_ item: LinkItem) -> Bool {
            switch effectiveTiming(item) {
            case .always: return true
            case .wifiOnly: return isWiFi
            case .cache, .manual: return false
            }
        }
        let prefetchTargetCount = targets
            .filter(prefetchEligible).count
        // The update's one prefetch run, opened
        // now so its diagnostics and clear
        // generation span the whole update, but
        // registering each work only when its
        // unit starts (deferred): progress
        // reporting and cancellation marks are
        // prepared for started work alone.
        let prefetchSession: NovelPrefetchCoordinator
            .RunSession? = prefetchTargetCount == 0
            ? nil
            : await NovelPrefetchCoordinator.shared
                .beginRun(
                    items: targets.filter(prefetchEligible),
                    mode: .batch, context: .batch,
                    deadline: deadline,
                    diagnostic: diagnostic,
                    deferredRegistration: true)
        var startedCount = 0
        var checkedCount = 0
        var checkQueuedCount = 0
        var checkFailedCount = 0
        var checkSkippedCount = 0
        var failureReasonCounts:
            [UpdateFailureReason: Int] = [:]
        var newSavedPageCount = 0
        diagnostic.stage(
            "サイト確認", result: "開始",
            counts: "対象=\(targets.count)")
        // One lane per host, in the order hosts
        // first appear in the target order: a
        // lane runs its sites one at a time, each
        // site's check then its prefetch, while
        // other hosts' lanes run beside it up to
        // the batch 並列数. A site never waits
        // inside a parallel slot for its host's
        // gate, and the deadline is judged before
        // each site starts, so sites not reached
        // stay unstarted for the next run.
        var hosts: [String] = []
        var byHost: [String: [LinkItem]] = [:]
        for item in targets {
            let host = item.updateHostKey
            if byHost[host] == nil { hosts.append(host) }
            byHost[host, default: []].append(item)
        }
        await BackgroundDiagnosticRun.$current
            .withValue(diagnostic) {
                await withTaskGroup(
                    of: LaneOutcome.self
                ) { group in
                    var nextHost = 0
                    var running = 0
                    func startNextLane() {
                        guard nextHost < hosts.count
                        else { return }
                        let works =
                            byHost[hosts[nextHost]] ?? []
                        nextHost += 1
                        running += 1
                        group.addTask {
                            var outcome = LaneOutcome()
                            for item in works {
                                // The shared next-page
                                // judgement, the same
                                // one the screen bulk
                                // update uses: start
                                // only when the time
                                // left covers this
                                // domain's previous
                                // measured page time.
                                // Otherwise the site
                                // stays unstarted for
                                // the next call, never
                                // a failure.
                                guard PageProcessingTimeStore
                                    .canStart(
                                        host: item
                                            .updateHostKey,
                                        deadline: deadline)
                                else { break }
                                // Register in the common
                                // update state before
                                // claiming the site mark:
                                // a pressed update can
                                // then tell this hidden
                                // work is moving, and a
                                // mark left without work
                                // can be told from a held
                                // one. Background work
                                // never overtakes the
                                // novel screen's priority
                                // wait, and never starts
                                // beside another unit of
                                // the same site; either
                                // way this round is
                                // 見送り, not a failure,
                                // and the next call
                                // retries the site.
                                let registration =
                                    await MainActor.run {
                                        () -> (
                                            NovelEpisodeFetchBudget,
                                            UUID
                                        )? in
                                        let center =
                                            SiteUpdateActivityCenter
                                                .shared
                                        guard !center
                                            .hasPriorityQueuedWork,
                                              center.movingWork(
                                                for: item.id)
                                                == nil
                                        else { return nil }
                                        let workID = center
                                            .begin(
                                                siteID: item.id,
                                                kind: .background,
                                                stage: .running,
                                                hostKey: item
                                                    .updateHostKey,
                                                visibleInList:
                                                    false)
                                        let budget =
                                            NovelEpisodeFetchBudget(
                                                limit: NovelStore
                                                    .shared
                                                    .domainSettings(
                                                        for: item)
                                                    .prefetchCount(
                                                        for: .batch))
                                        return (budget, workID)
                                    }
                                guard let (budget, workID) =
                                        registration
                                else {
                                    outcome.skipped += 1
                                    PageDiagnostic.record(
                                        "更新開始 裏処理は見送り 理由=優先待ちまたは同じサイト更新中")
                                    continue
                                }
                                firstCheckBox.mark()
                                outcome.started += 1
                                let checkOutcome =
                                    await checkOne(
                                        item,
                                        deadline: deadline,
                                        budget: budget,
                                        workID: workID)
                                switch checkOutcome {
                                case .confirmed:
                                    outcome.confirmed += 1
                                case .queued:
                                    outcome.queued += 1
                                case .skipped:
                                    outcome.skipped += 1
                                case .skippedUpdating:
                                    outcome.skipped += 1
                                case .failed(let reason):
                                    outcome.failed += 1
                                    outcome.failureReasons[
                                        reason, default: 0] += 1
                                }
                                // This site's prefetch,
                                // right after its check
                                // and without waiting
                                // for the extraction
                                // queue's judgement; a
                                // failed or 判定待ち
                                // check prefetches too,
                                // as before.
                                // A unit skipped because
                                // the site was already
                                // updating never
                                // prefetches, and a
                                // priority wait that
                                // appeared during the
                                // check goes before this
                                // background prefetch.
                                let priorityWaiting =
                                    await MainActor.run {
                                        SiteUpdateActivityCenter
                                            .shared
                                            .hasPriorityQueuedWork
                                    }
                                if checkOutcome
                                    != .skippedUpdating,
                                   !priorityWaiting,
                                   let prefetchSession,
                                   prefetchEligible(item),
                                   Date() < deadline {
                                    await NovelPrefetchCoordinator
                                        .shared.prefetch(
                                            item,
                                            in: prefetchSession,
                                            budget: budget)
                                }
                                let budgetDone =
                                    await MainActor.run {
                                        budget.done
                                    }
                                outcome.newSavedPages +=
                                    budgetDone
                                if let prefetchSession {
                                    await NovelPrefetchCoordinator
                                        .shared
                                        .noteNewSavedPages(
                                            prefetchSession,
                                            itemID: item.id,
                                            done: budgetDone)
                                }
                                await MainActor.run {
                                    SiteUpdateActivityCenter
                                        .shared.finish(workID)
                                }
                            }
                            return outcome
                        }
                    }
                    while nextHost < hosts.count
                        || running > 0 {
                        while nextHost < hosts.count,
                              running < max(
                                  1, parameters.parallelCount) {
                            startNextLane()
                        }
                        if running > 0,
                           let outcome = await group.next() {
                            running -= 1
                            startedCount += outcome.started
                            checkedCount += outcome.confirmed
                            checkQueuedCount += outcome.queued
                            checkFailedCount += outcome.failed
                            checkSkippedCount += outcome.skipped
                            for (reason, count)
                                in outcome.failureReasons {
                                failureReasonCounts[
                                    reason, default: 0] += count
                            }
                            newSavedPageCount +=
                                outcome.newSavedPages
                        }
                    }
                }
            }
        if let prefetchSession {
            await NovelPrefetchCoordinator.shared
                .finishRun(prefetchSession)
        }
        diagnostic.stage(
            "サイト確認",
            result: startedCount < targets.count
                ? "時間切れ"
                : (checkFailedCount > 0
                    ? "失敗"
                    : (checkQueuedCount > 0
                        ? "判定待ち" : "成功")),
            reason: startedCount < targets.count
                ? "全体期限超過"
                : (checkFailedCount > 0
                    ? "通信失敗または時間切れ"
                    : (checkQueuedCount > 0
                        ? "抽出キューで判定継続" : nil)),
            counts: "対象=\(targets.count) 開始=\(startedCount)"
                + " 成功=\(checkedCount)"
                + " 判定待ち=\(checkQueuedCount)"
                + " 失敗=\(checkFailedCount)"
                + " 見送り=\(checkSkippedCount)"
                + " 未開始=\(targets.count - startedCount)")
        // Queued saved pages due at this update opportunity
        // (常時, and Wi-Fi時のみ on Wi-Fi), within the same
        // time budget. 手動 entries wait for a manual
        // update and キャッシュ利用 entries for the site
        // to be opened, as on screen.
        if Date() < deadline {
            await BackgroundDiagnosticRun.$current
                .withValue(diagnostic) {
                    await SavedPagePendingProcessor.process(
                        opportunity: .background(isWiFi: isWiFi),
                        mode: .batch, deadline: deadline, tag: tag,
                        diagnostic: diagnostic)
                }
        } else {
            diagnostic.skip(stage: "保存待ち", reason: "時間切れ")
        }
        let residualText = await MainActor.run {
            SiteUpdateActivityCenter.shared
                .diagnosticResidualText
        }
        PageDiagnostic.record(
            "一括終了 種別=裏全更新 機会=裏処理 対象=\(targets.count)"
                + " 先取り対象=\(prefetchTargetCount)"
                + " 所要秒=\(Int(Date().timeIntervalSince(now)))"
                + " 準備秒="
                + "\(firstCheckBox.seconds(from: runStartedAt))"
                + " 開始=\(startedCount) 成功=\(checkedCount)"
                + " 失敗=\(checkFailedCount)"
                + UpdateFailureReason.breakdownSuffix(
                    failed: checkFailedCount,
                    counts: failureReasonCounts)
                + " 見送り=\(checkSkippedCount)"
                + " 未開始=\(targets.count - startedCount)"
                + " 新規保存ページ=\(newSavedPageCount) "
                + residualText)
        if checkQueuedCount > 0 {
            diagnostic.stage(
                "抽出判定", result: "判定待ち",
                reason: "抽出キューで判定継続",
                counts: "判定待ち=\(checkQueuedCount)")
        }
        diagnostic.finish(
            counts: "対象=\(targets.count) 成功=\(checkedCount)"
                + " 判定待ち=\(checkQueuedCount)"
                + " 失敗=\(checkFailedCount)"
                + " 先取り対象=\(prefetchTargetCount)",
            deadline: deadline)
        NotificationCenter.default.post(
            name: Notification.Name("pocketLink.notificationsChanged"),
            object: nil
        )
    }

    /// One background check's ending: confirmed
    /// (取得 / キャッシュ decided), queued
    /// (fetched; extraction and judgement
    /// continue in their queue), skipped (the
    /// walk reached the batch prefetch count;
    /// 見送り, never a failure), or failed.
    private enum CheckOutcome: Equatable {
        case confirmed, queued, skipped
        case skippedUpdating
        case failed(UpdateFailureReason)
    }

    /// One host lane's tally for the diagnostic:
    /// sites started, and how their checks ended.
    private struct LaneOutcome {
        var started = 0
        var confirmed = 0
        var queued = 0
        var skipped = 0
        var failed = 0
        var failureReasons: [UpdateFailureReason: Int] = [:]
        var newSavedPages = 0
    }

    private static func checkOne(
        _ item: LinkItem, deadline: Date,
        budget: NovelEpisodeFetchBudget,
        workID: UUID
    ) async -> CheckOutcome {
        let hasRegisteredWork = await MainActor.run {
            SiteUpdateActivityCenter.shared
                .hasOtherMovingWork(
                    for: item.id, excluding: workID)
        }
        guard let markToken = SiteCheckMarkStore
            .claimTokenRecoveringOrphan(
                item.id,
                hasRegisteredWork: hasRegisteredWork)
        else {
            PageDiagnostic.record(
                "更新開始 裏処理は見送り 理由=同じサイト更新中")
            return .skippedUpdating
        }
        defer {
            SiteCheckMarkStore.release(
                item.id, token: markToken)
        }
        guard let url = item.url
        else { return .failed(.other) }
        guard let cap = UpdateDeadline.timeout(
            configured: perSiteTimeout,
            deadline: deadline), cap > 1
        else { return .failed(.timeLimit) }

        let outcome: CheckOutcome = await withTaskGroup(
            of: CheckOutcome.self
        ) { group in
            group.addTask {
                await performCheck(
                    item: item, url: url,
                    deadline: deadline,
                    budget: budget,
                    onSiteAccessFinished: {
                        SiteCheckMarkStore.release(
                            item.id, token: markToken)
                    })
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(cap))
                return .failed(.timeLimit)
            }
            let first = await group.next()
                ?? .failed(.other)
            group.cancelAll()
            return first
        }
        // Failure means the cap hit or the network
        // failed; remember the failure time so the
        // next run moves on to other sites. A queued
        // judgement is neither: its result is not
        // decided yet.
        if case .failed = outcome {
            recordFailure(item.id)
        }
        return outcome
    }

    /// Returns confirmed when the update check
    /// decided 取得 / キャッシュ, queued when the
    /// page was fetched and its judgement
    /// continues in the extraction queue, and
    /// failed otherwise. Only
    /// check-result fields are written, and the
    /// latest stored items are re-read right before
    /// saving so foreground state (opened / read
    /// progress) is never clobbered. The last
    /// checked date moves only on a confirmed
    /// check (取得 / キャッシュ for a novel, a page
    /// that came back for an ordinary site), never
    /// on a failure; the broken-link mark follows
    /// the response either way.
    private static func performCheck(
        item: LinkItem, url: URL, deadline: Date,
        budget: NovelEpisodeFetchBudget,
        onSiteAccessFinished: (() -> Void)? = nil
    ) async -> CheckOutcome {
        let isNovel = await MainActor.run { NovelStore.shared.isNovel(item) }
        if isNovel {
            // The one unified novel check, the same
            // as the screen update: the
            // prefetch-basis page fetched once,
            // answering changed-or-not and the next
            // episode together. No separate HEAD
            // site check of the registered page.
            let outcome = await NovelStore.shared
                .checkForUpdate(
                    item, mode: .batch,
                    deadline: deadline,
                    budget: budget,
                    onSiteAccessFinished:
                        onSiteAccessFinished)
            switch outcome.kind {
            case .fresh, .cache:
                applyResult(
                    itemID: item.id, checkedAt: Date(),
                    broken: false)
                clearFailure(item.id)
                return .confirmed
            case .queued:
                // The queue completion stamps the
                // last-checked date when the
                // judgement decides; nothing is
                // recorded as confirmed here.
                return .queued
            case .skipped:
                // The walk reached the batch
                // prefetch count before deciding
                // the page: 見送り, not a failure,
                // and no failure time is recorded.
                return .skipped
            case .failed:
                if let broken = outcome.isLinkBroken {
                    applyResult(
                        itemID: item.id, checkedAt: nil,
                        broken: broken)
                }
                return .failed(
                    outcome.failureReason ?? .other)
            }
        }
        guard let headTimeout = UpdateDeadline.timeout(
            configured: perSiteTimeout,
            deadline: deadline)
        else { return .failed(.timeLimit) }
        await MainActor.run {
            SiteUpdateActivityCenter.shared
                .noteActivity(
                    siteID: item.id,
                    activity: .updateCheck)
        }
        var request = URLRequest(url: url, timeoutInterval: headTimeout)
        request.httpMethod = "HEAD"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        var statusCode: Int?
        if let (_, response) = try? await BrowserCookieSession.data(
                        for: request, deadline: deadline),
           let http = response as? HTTPURLResponse {
            statusCode = http.statusCode
            if http.statusCode == 405 || http.statusCode == 501 {
                guard let getTimeout = UpdateDeadline.timeout(
                    configured: perSiteTimeout,
                    deadline: deadline)
                else { return .failed(.timeLimit) }
                var getRequest = URLRequest(url: url, timeoutInterval: getTimeout)
                getRequest.httpMethod = "GET"
                getRequest.cachePolicy = .reloadIgnoringLocalCacheData
                if let (_, getResponse) = try? await BrowserCookieSession.data(
                            for: getRequest, deadline: deadline),
                   let getHTTP = getResponse as? HTTPURLResponse {
                    statusCode = getHTTP.statusCode
                }
            }
        }
        guard let statusCode else {
            return .failed(
                Date() >= deadline
                    ? .timeLimit : .fetchFailure)
        }
        let broken = UpdateLinkBrokenJudgement
            .isBroken(statusCode: statusCode)
        guard !UpdateLinkBrokenJudgement
            .isErrorStatus(statusCode) else {
            // A "no such page" answer sets the mark
            // and a login-required answer leaves it;
            // neither confirms the site, so the last
            // checked date stays.
            if let broken {
                applyResult(
                    itemID: item.id, checkedAt: nil,
                    broken: broken)
            }
            return .failed(.errorResponse)
        }
        applyResult(itemID: item.id, checkedAt: Date(), broken: false)
        clearFailure(item.id)
        return .confirmed
    }

    private static func applyResult(
        itemID: UUID, checkedAt: Date?, broken: Bool?
    ) {
        // Re-read the latest centre data right before saving, so
        // foreground state (opened / read progress) is never
        // clobbered; only the check-result fields change.
        guard CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists else { return }
        // One transaction across read-modify-write: parallel
        // checks finishing together must not clobber each
        // other's result.
        try? CoreDatabase.transaction {
            var data = CoreDatabase.loadLinkData()
            guard data.hasData,
                  let index = data.items.firstIndex(
                      where: { $0.id == itemID }) else { return }
            if let checkedAt {
                data.items[index].lastCheckedAt = checkedAt
            }
            if let broken {
                data.items[index].isLinkBroken = broken
            }
            CoreDatabase.saveLinkData(data)
        }
    }


    private static func loadFailures() -> [String: Double] {
        failureLock.lock()
        defer { failureLock.unlock() }
        return StoredJSON.load(
            [String: Double].self, key: failureKey,
            defaults: .standard) ?? [:]
    }

    private static func recordFailure(_ id: UUID) {
        failureLock.lock()
        defer { failureLock.unlock() }
        var failures = StoredJSON.load(
            [String: Double].self, key: failureKey,
            defaults: .standard) ?? [:]
        failures[id.uuidString] = Date().timeIntervalSince1970
        StoredJSON.save(failures, key: failureKey, defaults: .standard)
    }

    private static func clearFailure(_ id: UUID) {
        failureLock.lock()
        defer { failureLock.unlock() }
        guard var failures = StoredJSON.load(
                [String: Double].self, key: failureKey,
                defaults: .standard),
              failures[id.uuidString] != nil else { return }
        failures[id.uuidString] = nil
        StoredJSON.save(failures, key: failureKey, defaults: .standard)
    }

    /// Same Wi-Fi judgement as the screen: the default path using
    /// Wi-Fi, or a Wi-Fi-constrained path being satisfied (so a VPN
    /// on Wi-Fi still counts, and mobile data + VPN does not).
    static func currentIsWiFi() async -> Bool {
        await withCheckedContinuation { continuation in
            let box = WiFiJudgementBox(continuation: continuation)
            let monitor = NWPathMonitor()
            let wifiMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
            box.monitors = [monitor, wifiMonitor]
            monitor.pathUpdateHandler = { path in
                box.update(defaultUsesWiFi: path.usesInterfaceType(.wifi), wifiSatisfied: nil)
            }
            wifiMonitor.pathUpdateHandler = { path in
                box.update(defaultUsesWiFi: nil, wifiSatisfied: path.status == .satisfied)
            }
            let queue = DispatchQueue(label: "pocketLink.backgroundWiFi")
            monitor.start(queue: queue)
            wifiMonitor.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 1.5) {
                box.finish()
            }
        }
    }
}

private final class WiFiJudgementBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var defaultUsesWiFi: Bool?
    private var wifiSatisfied: Bool?
    var monitors: [NWPathMonitor] = []

    init(continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func update(defaultUsesWiFi: Bool?, wifiSatisfied: Bool?) {
        lock.lock()
        if let defaultUsesWiFi { self.defaultUsesWiFi = defaultUsesWiFi }
        if let wifiSatisfied { self.wifiSatisfied = wifiSatisfied }
        let bothKnown = self.defaultUsesWiFi != nil && self.wifiSatisfied != nil
        lock.unlock()
        if bothKnown { finish() }
    }

    func finish() {
        lock.lock()
        guard let continuation else {
            lock.unlock()
            return
        }
        self.continuation = nil
        let result = (defaultUsesWiFi ?? false) || (wifiSatisfied ?? false)
        let monitors = self.monitors
        lock.unlock()
        monitors.forEach { $0.cancel() }
        continuation.resume(returning: result)
    }
}

// MARK: - Shared badge-target derivation (no UI)

/// Badge target tags for a logical day, read from
/// UserDefaults with the same rules ContentView uses
/// (the stored day selections alone; nothing stored
/// means no target tags). The screen, background runs
/// and Shortcuts all read through here so the reading
/// exists once.
enum BackgroundBadgeTargets {
    /// Stored day selections per target tag, or none
    /// when nothing is stored yet.
    static func selections(
        defaults: UserDefaults = .standard
    ) -> [String: DaySelection] {
        StoredJSON.loadStringEncoded(
            [String: DaySelection].self,
            raw: AppSettings.string(
                .badgeDaySelectionsByTag, defaults: defaults))
            ?? [:]
    }

    static func tags(on logicalDay: Date, defaults: UserDefaults = .standard) -> BadgeTargetScope {
        let overrides = CoreDatabase.loadDayPeriods()
        return selections(defaults: defaults).targetScope(
            on: logicalDay, overrides: overrides)
    }

    static func tagDisplayOrder(categories: [String],
                                defaults: UserDefaults = .standard) -> [String] {
        _ = defaults
        let valid = Set(["すべて", "なし"] + categories)
        var order: [String] = []
        // Tag order is centre data in the database now.
        for tag in CoreDatabase.loadTagDisplayOrder(
            categories: categories)
        where valid.contains(tag) && !order.contains(tag) {
            order.append(tag)
        }
        if !order.contains("すべて") { order.insert("すべて", at: 0) }
        for tag in categories where !order.contains(tag) {
            if let noneIndex = order.firstIndex(of: "なし") {
                order.insert(tag, at: noneIndex)
            } else {
                order.append(tag)
            }
        }
        if !order.contains("なし") { order.append("なし") }
        return order
    }
}

// MARK: - Pending widget / Watch actions

/// Applies queued widget and Watch actions, the one path the
/// screen and background entrances share. The differences
/// between them stay explicit in `Mode` and `PointHooks`
/// instead of being silently unified:
///
/// - Points are a foreground moment (the user wants to see
///   points increase when the app opens), so only the screen
///   passes hooks; completions applied in the background are
///   awarded by reconcilePoints on the next open from their
///   done/completed timestamps, and an undo applied there
///   clears those timestamps so no point is awarded later.
/// - A future-task widget action finds the existing
///   occurrence on the screen, while the background creates
///   it with `ensureOccurrence` when it is not there yet.
/// - A Watch undo is applied at both entrances, judged
///   by its operation day like every Watch action.
/// - Face ID lock: the screen holds pending actions until
///   unlock, and a background process cannot know whether
///   the app is currently unlocked, so with the lock on the
///   background drains nothing and the actions wait for the
///   next unlock, as before.
/// - Site actions are judged once by operation day (from
///   the operation time and the current day-boundary
///   setting); a previous day's action settles against
///   that day and never overwrites today's state.
@MainActor
enum PendingActionApplier {
    enum Mode {
        case foreground
        case background
    }

    /// Foreground-only point handling for widget actions.
    struct PointHooks {
        var isAwardable: (
            _ action: PhoneWidgetAction,
            _ actionDay: Date, _ logicalToday: Date
        ) -> Bool = { _, _, _ in false }
        var awardSiteDone: (_ siteID: UUID, _ actionDay: Date) -> Void =
            { _, _ in }
        var revokeSiteDone: (_ siteID: UUID, _ actionDay: Date) -> Void =
            { _, _ in }
        var awardTaskDone: (_ occurrenceID: UUID) -> Void = { _ in }
        var revokeTaskDone: (_ occurrenceID: UUID) -> Void = { _ in }
    }

    /// Background entry: drains and applies both queues.
    /// Returns true when anything was applied.
    @discardableResult
    static func applyInBackground(
        linkStore: LinkStore, taskStore: TaskStore,
        diagnostic: BackgroundDiagnosticRun? = nil
    ) -> Bool {
        guard !AppLockStore.currentConfig().enabled else {
            diagnostic?.skip(
                stage: "操作反映", reason: "FaceIDロック")
            return false
        }
        var applied = false
        applied = applyWatchActions(
            WatchSyncManager.shared.drainPendingActions(),
            linkStore: linkStore, taskStore: taskStore,
            mode: .background) || applied
        applied = applyWidgetActions(
            PhoneWidgetSync.drainPendingActions(),
            linkStore: linkStore, taskStore: taskStore,
            mode: .background,
            hooks: backgroundPointHooks(taskStore: taskStore))
            || applied
        diagnostic?.stage(
            "操作反映",
            result: applied ? "成功" : "対象0",
            counts: "反映=\(applied ? 1 : 0)")
        return applied
    }

    /// Returns true when there were actions to apply (the
    /// screen then refreshes badge, record, toast and
    /// notifications, even if every action turned out stale).
    /// Background settlement: a late widget action is paid
    /// when it is applied, at whatever age, so pruning
    /// settled records can never lose it. Pause never pays.
    private static func backgroundPointHooks(
        taskStore: TaskStore
    ) -> PointHooks {
        PointHooks(
            isAwardable: { action, actionDay, logicalToday in
                action.action == "done"
                    && action.createdAt
                        >= RewardPointsStore().activatedAt
                    && actionDay <= logicalToday
            },
            awardSiteDone: { siteID, actionDay in
                RewardPointsStore().award(
                    key: "\(DayRecordRefresher.dayKey(forLogicalDay: actionDay))|site-\(siteID.uuidString)|done",
                    points: 1)
            },
            revokeSiteDone: { siteID, actionDay in
                RewardPointsStore().revoke(
                    key: "\(DayRecordRefresher.dayKey(forLogicalDay: actionDay))|site-\(siteID.uuidString)|done",
                    points: 1)
            },
            awardTaskDone: { occurrenceID in
                RewardPointsStore().award(
                    key: "task-\(occurrenceID.uuidString)|done",
                    points: 1)
            },
            revokeTaskDone: { occurrenceID in
                RewardPointsStore().revoke(
                    key: "task-\(occurrenceID.uuidString)|done",
                    points: 1)
            })
    }

    @discardableResult
    static func applyWatchActions(
        _ actions: [WatchAction],
        linkStore: LinkStore, taskStore: TaskStore,
        mode: Mode
    ) -> Bool {
        guard !actions.isEmpty else { return false }
        let boundary = DayBoundary(
            minutes: taskStore.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        var pastDays: Set<Date> = []
        for action in actions.sorted(by: { $0.createdAt < $1.createdAt }) {
            let actionDay = boundary.logicalDate(
                for: action.createdAt)
            if actionDay < logicalToday {
                pastDays.insert(actionDay)
            }
            if action.entryID == "pomodoro" {
                // The iPhone state is the source of truth. A queued
                // Watch tap based on an older state must not override
                // a change made on the iPhone after the tap.
                let current = PomodoroStore.loadEffectiveState()
                if let base = action.basePomodoroUpdatedAt,
                   current.updatedAt > base {
                    continue
                }
                _ = PomodoroStore.perform(action: action.action,
                                          at: action.createdAt)
            } else if action.entryID.hasPrefix("site-"),
               let id = UUID(uuidString: String(action.entryID.dropFirst(5))),
               let item = linkStore.items.first(where: { $0.id == id }) {
                applyWatchSiteAction(
                    action, item: item, actionDay: actionDay,
                    logicalToday: logicalToday,
                    boundary: boundary, linkStore: linkStore)
            } else if action.entryID.hasPrefix("task-"),
                      let id = UUID(uuidString: String(action.entryID.dropFirst(5))) {
                let hooks = backgroundPointHooks(
                    taskStore: taskStore)
                applyTaskAction(
                    occurrenceID: id, action: action.action,
                    at: action.createdAt, restoreStartedAt: nil,
                    awardable: action.action == "done"
                        && action.createdAt
                            >= RewardPointsStore().activatedAt
                        && actionDay <= logicalToday,
                    hooks: hooks,
                    allowsUndo: true,
                    taskStore: taskStore)
            }
        }
        // Settle each past day the actions belonged to, at
        // every entrance (screen and background alike), so
        // the day record matches the operation day.
        for day in pastDays.sorted() {
            BackgroundDayRecordSaver.save(
                day: day, linkStore: linkStore,
                taskStore: taskStore)
        }
        return true
    }

    /// One Watch site action, judged by its operation day.
    /// Today's action changes the current state as before.
    /// A past day's action never overwrites a later state:
    /// done settles into done history and the point ledger
    /// for that day, skip settles into the day record, and
    /// undo removes that day's settlement. When no later
    /// state exists, the action records at its own time,
    /// which belongs to the past day and does not show as
    /// today's state.
    private static func applyWatchSiteAction(
        _ action: WatchAction, item: LinkItem,
        actionDay: Date, logicalToday: Date,
        boundary: DayBoundary, linkStore: LinkStore
    ) {
        let points = RewardPointsStore()
        let pointKey = "\(DayRecordRefresher.dayKey(forLogicalDay: actionDay))|site-\(item.id.uuidString)|done"
        let stateDates = [item.doneAt, item.skippedAt,
                          item.startedAt].compactMap { $0 }
        let hasLaterDayState = stateDates.contains {
            boundary.logicalDate(for: $0) > actionDay
        }
        let hasLaterSameDayState = stateDates.contains {
            $0 > action.createdAt
                && boundary.logicalDate(for: $0) == actionDay
        }
        switch action.action {
        case "start":
            guard !hasLaterDayState, !hasLaterSameDayState
            else { return }
            linkStore.startToday(item, at: action.createdAt)
        case "pause":
            guard actionDay == logicalToday else { return }
            _ = linkStore.pauseToday(item, at: action.createdAt)
        case "done":
            if hasLaterSameDayState { return }
            if hasLaterDayState {
                DoneHistoryStore.record(
                    kind: .site, sourceID: item.id,
                    name: item.title, at: action.createdAt)
            } else {
                linkStore.setDoneToday(
                    item, true, at: action.createdAt)
            }
            if action.createdAt >= points.activatedAt,
               actionDay <= logicalToday {
                points.award(key: pointKey, points: 1)
            }
        case "skip":
            if hasLaterSameDayState { return }
            if hasLaterDayState {
                var settled = UserDefaults.standard.dictionary(
                    forKey: BackgroundDayRecordSaver
                        .settledSiteSkipsKey)
                    as? [String: String] ?? [:]
                settled[action.id.uuidString] =
                    "\(DayRecordRefresher.dayKey(forLogicalDay: actionDay))|\(item.id.uuidString)"
                UserDefaults.standard.set(
                    settled,
                    forKey: BackgroundDayRecordSaver
                        .settledSiteSkipsKey)
                DoneHistoryStore.remove(
                    kind: .site, sourceID: item.id,
                    logicalDay: actionDay)
            } else {
                linkStore.setSkippedToday(
                    item, true, at: action.createdAt)
            }
        case "undoDone":
            if let doneAt = item.doneAt,
               boundary.logicalDate(for: doneAt) == actionDay {
                linkStore.setDoneToday(
                    item, false, at: action.createdAt)
            } else {
                DoneHistoryStore.remove(
                    kind: .site, sourceID: item.id,
                    logicalDay: actionDay)
            }
            points.revoke(key: pointKey, points: 1)
        case "undoSkip":
            if let skippedAt = item.skippedAt,
               boundary.logicalDate(for: skippedAt) == actionDay {
                linkStore.setSkippedToday(item, false)
            }
            var settled = UserDefaults.standard.dictionary(
                forKey: BackgroundDayRecordSaver
                    .settledSiteSkipsKey)
                as? [String: String] ?? [:]
            let settledValue =
                "\(DayRecordRefresher.dayKey(forLogicalDay: actionDay))|\(item.id.uuidString)"
            settled = settled.filter { $0.value != settledValue }
            UserDefaults.standard.set(
                settled,
                forKey: BackgroundDayRecordSaver
                    .settledSiteSkipsKey)
        default:
            break
        }
    }

    @discardableResult
    static func applyWidgetActions(
        _ actions: [PhoneWidgetAction],
        linkStore: LinkStore, taskStore: TaskStore,
        mode: Mode, hooks: PointHooks = PointHooks()
    ) -> Bool {
        guard !actions.isEmpty else { return false }
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        for action in actions.sorted(by: { $0.createdAt < $1.createdAt }) {
            let actionDay = boundary.logicalDate(for: action.createdAt)
            let awardable = hooks.isAwardable(
                action, actionDay, logicalToday)
            if action.entryID.hasPrefix("site-"),
               let id = UUID(uuidString: String(action.entryID.dropFirst(5))),
               let item = linkStore.items.first(where: { $0.id == id }) {
                if action.action == "start" {
                    if actionDay == logicalToday {
                        linkStore.startToday(item, at: action.createdAt)
                    }
                } else if actionDay == logicalToday {
                    if action.action == "done" {
                        linkStore.setDoneToday(item, true, at: action.createdAt)
                    } else if action.action == "skip" {
                        linkStore.setSkippedToday(item, true, at: action.createdAt)
                    } else if action.action == "pause" {
                        // Sites cannot be paused: a queued
                        // pause (for example from an older
                        // widget) leaves the started site
                        // showing as started. Task pause is
                        // unchanged below.
                    } else if action.action == "tomorrow"
                                || action.action == "undoTomorrow" {
                        // Sites cannot be postponed: the
                        // widget's additional action becomes
                        // また今度 for a site, so a
                        // queued tomorrow (for example from
                        // a stale widget) is ignored. Task
                        // tomorrow is handled below.
                    } else if action.action == "undoDone" {
                        linkStore.setDoneToday(item, false, at: action.createdAt)
                        hooks.revokeSiteDone(id, actionDay)
                        if let startedAt = action.restoreStartedAt {
                            linkStore.startToday(item, at: startedAt)
                        }
                    } else if action.action == "undoSkip" {
                        linkStore.setSkippedToday(item, false)
                        if let startedAt = action.restoreStartedAt {
                            linkStore.startToday(item, at: startedAt)
                        }
                    }
                }
                if awardable {
                    hooks.awardSiteDone(id, actionDay)
                }
            } else if action.entryID.hasPrefix("task-future-") {
                // "task-future-<definitionUUID>-<epoch>"
                let rest = String(action.entryID.dropFirst("task-future-".count))
                let parts = rest.split(separator: "-")
                // UUID itself contains dashes; the epoch is the last part.
                if let epochText = parts.last, let epoch = Double(epochText) {
                    let definitionText = rest.dropLast(epochText.count + 1)
                    if let definitionID = UUID(uuidString: String(definitionText)) {
                        let scheduledDay = Calendar.current.startOfDay(
                            for: Date(timeIntervalSince1970: epoch))
                        let occurrenceID: UUID?
                        switch mode {
                        case .foreground:
                            occurrenceID = taskStore.occurrences.first(where: {
                                $0.definitionID == definitionID
                                    && !$0.manuallyCreated
                                    && Calendar.current.startOfDay(
                                        for: $0.scheduledDay) == scheduledDay
                                    && (action.action.hasPrefix("undo")
                                        ? $0.status != .deleted
                                        : $0.status == .pending)
                            })?.id
                        case .background:
                            occurrenceID = taskStore.ensureOccurrence(
                                definitionID: definitionID,
                                scheduledDay: scheduledDay)
                        }
                        if let occurrenceID {
                            applyTaskAction(
                                occurrenceID: occurrenceID,
                                action: action.action,
                                at: action.createdAt,
                                restoreStartedAt: action.restoreStartedAt,
                                awardable: awardable, hooks: hooks,
                                allowsUndo: true, taskStore: taskStore)
                        }
                    }
                }
            } else if action.entryID.hasPrefix("task-"),
                      let id = UUID(uuidString: String(action.entryID.dropFirst(5))),
                      taskStore.occurrences.contains(where: {
                          $0.id == id && $0.status != .deleted
                      }) {
                applyTaskAction(
                    occurrenceID: id, action: action.action,
                    at: action.createdAt,
                    restoreStartedAt: action.restoreStartedAt,
                    awardable: awardable, hooks: hooks,
                    allowsUndo: true, taskStore: taskStore)
            }
        }
        return true
    }

    private static func applyTaskAction(
        occurrenceID: UUID, action: String, at date: Date,
        restoreStartedAt: Date?, awardable: Bool,
        hooks: PointHooks, allowsUndo: Bool,
        taskStore: TaskStore
    ) {
        var applied = true
        switch action {
        case "start":
            taskStore.start(occurrenceID: occurrenceID, at: date)
        case "pause":
            applied = taskStore.pause(occurrenceID: occurrenceID, at: date)
        case "done":
            taskStore.complete(occurrenceID: occurrenceID, at: date)
        case "skip":
            taskStore.skip(occurrenceID: occurrenceID, at: date)
        case "tomorrow":
            // 明日にする. A dateless task is disabled inside
            // postponeToTomorrow itself, so a queued action
            // for one (stale widget, or the date was cleared
            // after the tap) moves nothing.
            taskStore.postponeToTomorrow(occurrenceID: occurrenceID)
        case "undoTomorrow":
            if allowsUndo {
                taskStore.undoPostponeToTomorrow(
                    occurrenceID: occurrenceID)
                if let restoreStartedAt {
                    taskStore.start(occurrenceID: occurrenceID, at: restoreStartedAt)
                }
            }
        case "undoDone", "undoSkip":
            if allowsUndo,
               taskStore.reopen(
                occurrenceID: occurrenceID, at: date) {
                if let restoreStartedAt {
                    taskStore.start(occurrenceID: occurrenceID, at: restoreStartedAt)
                }
                if action == "undoDone" {
                    hooks.revokeTaskDone(occurrenceID)
                }
            }
        default:
            break
        }
        if awardable, applied {
            hooks.awardTaskDone(occurrenceID)
        }
    }
}

// MARK: - Yesterday's day record (day rollover)

/// Finalises yesterday's day record at rollover, from the stored
/// done/skipped timestamps and task occurrences, so the record
/// calendar and stamp judgement are right even when the app was
/// not opened after yesterday's completions. Today's record is
/// left to the foreground / backup refresh as before.
@MainActor
enum BackgroundDayRecordSaver {
    /// Late Watch site skips settled against a past day
    /// while today's site state already moved on. The site
    /// itself holds only one state, so the settled skip is
    /// kept here (action ID -> "dayKey|siteID") for the day
    /// record recomputation below.
    static let settledSiteSkipsKey =
        "pocketLink.watchSettledSiteSkips.v1"

    static func saveYesterday(linkStore: LinkStore, taskStore: TaskStore) {
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        guard let yesterday = Calendar.current.date(
            byAdding: .day, value: -1, to: logicalToday)
        else { return }
        save(day: yesterday, linkStore: linkStore,
             taskStore: taskStore)
    }

    static func save(day yesterday: Date,
                     linkStore: LinkStore, taskStore: TaskStore) {
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        var records = CoreDatabase.loadDayRecords()
        let key = DayRecordRefresher.dayKey(forLogicalDay: yesterday)
        let badgeTags = BackgroundBadgeTargets.tags(on: yesterday)
        func inScope(_ item: LinkItem) -> Bool {
            badgeTags.includes(tags: item.tagNames)
        }
        func wasOn(_ date: Date?) -> Bool {
            guard let date else { return false }
            return boundary.logicalDate(for: date) == yesterday
        }
        let targets = linkStore.items.filter {
            $0.isArchived != true && !$0.isOptionalSite && inScope($0)
        }
        let optionalTargets = linkStore.items.filter {
            $0.isArchived != true && $0.isOptionalSite && inScope($0)
        }
        // Yesterday's occurrences are judged by their
        // display definition: a finished one by its frozen
        // version, and one left behind by a deleted
        // definition still counts in yesterday's record.
        let displayDefinitions =
            taskStore.displayDefinitionsByOccurrenceID()
        let taskOccurrences = taskStore.occurrences.filter { occurrence in
            guard occurrence.status != .deleted,
                  let definition = displayDefinitions[occurrence.id]
            else { return false }
            let effective = EffectiveTaskValues(
                definition: definition, occurrence: occurrence)
            // Which day an occurrence belongs to is
            // judged in one place, shared with the
            // all-done bonus: a dateless task by when
            // it was finished / taken out, a dated one
            // by its effective day, and an overdue one
            // also by a later day it was taken out
            // for. One still pending and untouched
            // yesterday was a target too, like a site,
            // but only a finished / skipped one can be
            // told apart from today's here, so the
            // untouched case follows the foreground
            // record written while it was yesterday.
            guard occurrence.belongsToDayRecord(
                day: yesterday, definition: definition,
                boundary: boundary) else { return false }
            return badgeTags.includes(tags: effective.tags)
        }
        // A late Watch completion settled against this day
        // lives in done history even when today's site state
        // has moved on; count it once, by site.
        let historySiteIDs = Set(DoneHistoryStore.load()
            .filter {
                $0.kind == .site
                    && Calendar.current.isDate(
                        $0.logicalDay, inSameDayAs: yesterday)
            }
            .map(\.sourceID))
        func doneOnDay(_ item: LinkItem) -> Bool {
            wasOn(item.doneAt) || historySiteIDs.contains(item.id)
        }
        let settledSkips = UserDefaults.standard.dictionary(
            forKey: settledSiteSkipsKey) as? [String: String] ?? [:]
        let settledSkipSiteIDs = Set(settledSkips.values.compactMap {
            value -> UUID? in
            let parts = value.split(separator: "|")
            guard parts.count == 2, String(parts[0]) == key
            else { return nil }
            return UUID(uuidString: String(parts[1]))
        })
        func skippedOnDay(_ item: LinkItem) -> Bool {
            wasOn(item.skippedAt)
                || settledSkipSiteIDs.contains(item.id)
        }
        let existing = records[key]
        let record = DayRecord(
            doneCount: targets.filter(doneOnDay).count
                + taskOccurrences.filter {
                    $0.status == .completed
                        && $0.pausedCompletion != true
                }.count,
            targetCount: targets.count + taskOccurrences.count,
            hasSkipped: targets.contains(where: skippedOnDay)
                || taskOccurrences.contains {
                    $0.status == .skipped || wasOn($0.skippedAt)
                },
            memo: existing?.memo,
            bonusCount: optionalTargets.filter(doneOnDay).count,
            dailyPhotoFileName: existing?.dailyPhotoFileName,
            expiredCount: taskOccurrences.filter {
                $0.status == .expired
            }.count,
            skippedCount: targets.filter(skippedOnDay).count
                + taskOccurrences.filter {
                    $0.status == .skipped
                        || ($0.status == .pending
                            && wasOn($0.skippedAt))
                }.count)
        // Do not invent an empty record for a day with no targets
        // and no existing record.
        guard existing != nil || record.targetCount > 0 else { return }
        guard records[key] != record else { return }
        records[key] = record
        if CoreDatabase.databaseExists
            || CoreDatabase.legacyDataExists {
            CoreDatabase.saveDayRecords(records)
        }
    }
}

// MARK: - Watch snapshot (background)

/// Publishes the Watch snapshot from stored data, the background
/// counterpart of ContentView.watchSnapshot. WatchSyncManager
/// itself stays silent when no Watch app is installed.
@MainActor
enum BackgroundWatchPublisher {
    static func publish(
        linkStore: LinkStore, taskStore: TaskStore,
        diagnostic: BackgroundDiagnosticRun? = nil
    ) {
        diagnostic?.stageStart("Watch用データ作成")
        let defaults = UserDefaults.standard
        let todayOnly = AppSettings.string(
            .watchScope, defaults: defaults) == "today"
        let includeOptional = AppSettings.bool(
            .watchIncludeOptional, defaults: defaults)
        let badgeTags = BackgroundBadgeTargets.tags(
            on: DayBoundary.logicalDate(for: Date()))
        func inScope(_ item: LinkItem) -> Bool {
            badgeTags.includes(tags: item.tagNames)
        }
        let sitePool = linkStore.items.filter { item in
            guard item.isArchived != true,
                  includeOptional || !item.isOptionalSite else { return false }
            return !todayOnly || inScope(item)
        }
        let taskPool = taskStore.visibleCards().filter { card in
            (!todayOnly
             || badgeTags.includes(tags: card.effective.tags))
                && linkStore.isShownInAll(
                    tags: card.effective.tags)
        }
        let sortMode = AppSettings.string(.sortMode, defaults: defaults)
        let entries = WatchEntryBuilder.entries(
            sitePool: sitePool,
            taskPool: taskPool,
            sortMode: sortMode,
            linkStore: linkStore,
            dayBoundaryMinutes: taskStore.dayBoundaryMinutes)
        let boundary = DayBoundary(
            minutes: taskStore.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        let dayRecords = CoreDatabase.loadDayRecords()
        let record = dayRecords[
            DayRecordRefresher.dayKey(forLogicalDay: logicalToday)]
        var note = DailyNoteDisplaySnapshot(
            logicalDay: logicalToday,
            memo: record?.memo ?? "",
            photoFileName: record?.dailyPhotoFileName)
        if let fileName = note.photoFileName,
           let image = DailyNotePhotoStore.loadImage(fileName: fileName) {
            let maxSide: CGFloat = 240
            let scale = min(1, maxSide / max(image.size.width, image.size.height))
            let target = CGSize(width: max(1, image.size.width * scale),
                                height: max(1, image.size.height * scale))
            let renderer = UIGraphicsImageRenderer(size: target)
            let resized = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: target))
            }
            note.photoData = resized.jpegData(compressionQuality: 0.7)
        }
        diagnostic?.stageEnd(
            "Watch用データ作成",
            counts: "件数=\(entries.count)")
        diagnostic?.stageStart("Watch送信")
        WatchSyncManager.shared.activate()
        WatchSyncManager.shared.publish(WatchSnapshot(
            generatedAt: Date(),
            scope: todayOnly ? "today" : "all",
            includeOptional: includeOptional,
            entries: entries,
            pomodoro: WatchPomodoroSnapshot(
                state: PomodoroStore.loadEffectiveState(),
                settings: PomodoroStore.loadSettings()),
            healthSteps: HealthStepsStore().displaySnapshot(boundary: boundary),
            dayBoundaryMinutes: taskStore.dayBoundaryMinutes,
            dailyNote: note,
            hideTitles: AppLockStore.currentConfig().hidesWatchTitles))
        diagnostic?.stageEnd("Watch送信")
    }
}

// MARK: - Weather task creation (shared)

/// Creates today's one-off weather task. Shared by the foreground
/// check and the day-rollover Shortcut so both make exactly the
/// same task: 1回だけ, deadline at the end of the day with
/// automatic expiry, start time and tag from the weather settings.
@MainActor
enum WeatherTaskCreator {
    static func create(kind: WeatherTaskKind, logicalDay: Date,
                       memo: String, title: String,
                       linkStore: LinkStore, taskStore: TaskStore,
                       weather: WeatherTaskStore) -> Bool {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: logicalDay)
        // The same kind for the day counts as existing whatever
        // place name the title carries (or none, made by hand).
        // A repeating definition with the same title also counts,
        // so a weather task that somehow became a repeat is not
        // duplicated; it is left as the user has it.
        let alreadyExists = taskStore.definitions.contains { definition in
            (definition.text == title
                || definition.text == kind.title
                || definition.text.hasPrefix("\(kind.title)（"))
                && (calendar.startOfDay(for: definition.startDay) == day
                    || definition.repeatKind != .once)
        }
        if alreadyExists { return true }
        let taskTags = linkStore.categories.filter { taskStore.isTaskTag($0) }
        // The old 「一番上のタスクタグ」 choice converts
        // once here too, so a background creation before
        // the settings are ever opened keeps its tag.
        weather.convertLegacyTaskTagIfNeeded(
            taskTagsInOrder: taskTags)
        // Only tags that are still task tags go on the
        // created task; none left means タグなし, and no
        // tag is created for it.
        let tags = TaskTags.ordered(
            weather.taskTags.filter { taskTags.contains($0) },
            by: taskTags)
        taskStore.upsertDefinition(TaskDefinition(
            tags: tags,
            text: title,
            memo: memo,
            hour: weather.startHour,
            minute: weather.startMinute,
            repeatKind: .once,
            startDay: day,
            endDay: day,
            isEnabled: false,
            hasStartTime: weather.startTimeEnabled,
            deadlineKind: .endOfDay,
            autoExpire: true))
        return true
    }
}

// MARK: - Share-sheet inbox import (shared)

/// Imports sites added through the share sheet. One component
/// for the foreground and every background update, so a shared
/// site appears without waiting for the app to open. With Face
/// ID lock on, background import waits for unlock like pending
/// widget actions do.
@MainActor
enum ShareSiteImporter {
    @discardableResult
    static func importInbox(
        linkStore: LinkStore,
        confirmation: Bool,
        lockEnabled: Bool,
        diagnostic: BackgroundDiagnosticRun? = nil
    ) -> Bool {
        let entries = ShareSiteStore.loadInbox()
        guard !entries.isEmpty else {
            publishCatalog(linkStore: linkStore,
                           confirmation: confirmation,
                           lockEnabled: lockEnabled)
            diagnostic?.stage(
                "共有取り込み", result: "対象0",
                counts: "取り込み=0")
            return false
        }
        // A shared URL is already registered when it
        // matches a registration's base page URL or its
        // contents URLs, judged with the one normalisation
        // (`ShareSiteStore.normalizedURLString`).
        // Deletion-pending registrations still count:
        // they may be undone. The shared URL itself is
        // registered as the base page URL; a shared
        // contents page is corrected in the edit screen.
        var known = Set(
            linkStore.allRegistrations.flatMap { item in
                ([item.urlString]
                    + item.registeredContentsURLStrings)
                    .map(ShareSiteStore.normalizedURLString)
            })
        var imported = false
        for entry in entries.sorted(by: { $0.createdAt < $1.createdAt }) {
            let normalized = ShareSiteStore.normalizedURLString(entry.urlString)
            guard !known.contains(normalized),
                  let url = URL(string: entry.urlString),
                  ShareSiteStore.isSupportedScheme(url) else { continue }
            known.insert(normalized)
            linkStore.upsert(LinkItem(
                title: entry.title,
                urlString: entry.urlString,
                category: entry.tags.first,
                tags: entry.tags,
                createdAt: entry.createdAt,
                isOptional: LinkItem.newSiteIsOptional
            ))
            imported = true
        }
        ShareSiteStore.removeFromInbox(ids: Set(entries.map(\.id)))
        publishCatalog(linkStore: linkStore,
                       confirmation: confirmation,
                       lockEnabled: lockEnabled)
        diagnostic?.stage(
            "共有取り込み",
            result: imported ? "成功" : "対象0",
            counts: "取り込み=\(imported ? 1 : 0)")
        return imported
    }

    static func publishCatalog(linkStore: LinkStore,
                               confirmation: Bool,
                               lockEnabled: Bool) {
        ShareSiteStore.saveCatalog(ShareSiteCatalog(
            // Base page URLs and contents URLs of every
            // registration, so the extension's duplicate
            // check matches the import judgement above.
            urls: linkStore.allRegistrations.flatMap { item in
                [item.urlString]
                    + item.registeredContentsURLStrings
            },
            // Normal tags only: task tags never go on
            // a site, so the confirmation screen does
            // not offer them.
            tags: linkStore.categories.filter {
                CoreDatabase.loadTaskData()
                    .tagKinds[$0] != .task
            },
            confirmation: confirmation,
            updatedAt: Date(),
            lockEnabled: lockEnabled,
            novelDomains: NovelStore.storedSettings()
                .domains,
            siteDefaultTagsDefined:
                DefaultTags.defined(.site) != nil,
            siteDefaultTags:
                DefaultTags.defined(.site) ?? [],
            novelDefaultTagsDefined:
                DefaultTags.defined(.novel) != nil,
            novelDefaultTags:
                DefaultTags.defined(.novel) ?? []
        ))
    }

    /// Background entry: settings come from stored values.
    @discardableResult
    static func importInboxInBackground(
        linkStore: LinkStore,
        diagnostic: BackgroundDiagnosticRun? = nil
    ) -> Bool {
        let lock = AppLockStore.currentConfig()
        guard !lock.enabled else {
            diagnostic?.skip(
                stage: "共有取り込み", reason: "FaceIDロック")
            return false
        }
        let confirmation = AppSettings.bool(.shareSiteConfirmation)
        return importInbox(linkStore: linkStore,
                           confirmation: confirmation,
                           lockEnabled: lock.enabled,
                           diagnostic: diagnostic)
    }
}

// MARK: - Background notification rebuild

/// Rebuilds remaining notifications and reminders from stored
/// data within the 64 pending-request limit, in the same
/// priority order as the foreground: reminders/signing/backup
/// are estimated first, remaining notifications use the rest,
/// and reminders are then capped to what is left. Reminder
/// conditions are judged from the same context, so the
/// background and foreground never disagree. Used by the home
/// screen update, day rollover, and after automatic cleanup.
@MainActor
enum BackgroundNotificationUpdater {
    /// Returns false when stored data cannot be read and the
    /// rebuild was skipped, so callers can record the skip.
    @discardableResult
    static func rebuild(
        linkStore: LinkStore,
        taskStore: TaskStore,
        diagnostic: BackgroundDiagnosticRun? = nil
    ) async -> Bool {
        diagnostic?.stageStart("通知再予約")
        guard !StartupGuard.blocksDerivedRebuild else {
            diagnostic?.skip(
                stage: "通知再予約",
                reason: "保存データを読めない")
            return false
        }
        let notificationStore = RemainingNotificationStore()
        let reminderStore = ReminderStore()
        let context = RemainingNotificationContext(
            items: linkStore.items,
            badgeDaySelectionsByTag: BackgroundBadgeTargets.selections(),
            dayPeriodOverrides: CoreDatabase.loadDayPeriods(),
            taskCards: taskStore.visibleCards(),
            taskDefinitions: taskStore.definitions,
            displayDefinitionsByOccurrenceID:
                taskStore.displayDefinitionsByOccurrenceID(),
            definitionsIncludingDeleted:
                taskStore.definitionsIncludingDeleted,
            taskOccurrences: taskStore.occurrences,
            taskTags: Set(linkStore.categories.filter { taskStore.isTaskTag($0) }),
            tagOrder: BackgroundBadgeTargets.tagDisplayOrder(
                categories: linkStore.categories),
            dayBoundaryMinutes: taskStore.dayBoundaryMinutes
        )
        let rebuilt = await NotificationRebuilder.rebuild(
            notificationStore: notificationStore,
            reminderStore: reminderStore,
            context: context,
            requestPermission: false,
            diagnostic: diagnostic)
        NotificationCenter.default.post(
            name: Notification.Name("pocketLink.notificationsChanged"),
            object: nil
        )
        if rebuilt {
            diagnostic?.stageEnd("通知再予約")
        } else {
            diagnostic?.skip(
                stage: "通知再予約", reason: "中断")
        }
        return rebuilt
    }
}

// MARK: - Home screen update (ホーム画面を更新する（裏）)

/// Refreshes the badge, widget snapshot, notifications and Live
/// Activities from stored data, without opening the app. This is
/// the background counterpart of ContentView.refreshNotifications
/// plus updateBadge, reading settings from UserDefaults.
@MainActor
enum BackgroundHomeUpdater {
    /// Rebuilds badge/notifications/widget/Watch/Live Activities
    /// after an action that arrived while the app UI is not alive
    /// (Watch action, notification action, Live Activity button).
    /// When the app is active, ContentView's observers do the same
    /// refresh from the live stores, so this stays out of the way.
    static func runIfAppNotActive() async {
        guard UIApplication.shared.applicationState != .active else { return }
        await run(caller: .backgroundEntrance)
    }

    static func run(
        caller: BackgroundDiagnosticCaller = .backgroundEntrance
    ) async {
        let diagnostic = BackgroundDiagnosticRun(
            entrance: "ホーム画面更新", caller: caller)
        guard !StartupGuard.blocksDerivedRebuild else {
            diagnostic.skip(
                stage: "判定", reason: "保存データを読めない")
            return
        }
        diagnostic.stage("判定")
        let linkStore = LinkStore()
        let taskStore = TaskStore(generateOnInit: false)
        // Reflect widget / Watch taps first, then generate today's
        // occurrences, so everything below shows the latest state.
        PendingActionApplier.applyInBackground(
            linkStore: linkStore, taskStore: taskStore,
            diagnostic: diagnostic)
        taskStore.generateOccurrencesEndingPomodoroIfNeeded()
        diagnostic.stage("繰り返し生成")
        let defaults = UserDefaults.standard

        // Badge
        diagnostic.stageStart("バッジ件数計算")
        let badgeCountMode = AppSettings.string(
            .badgeCountMode, defaults: defaults)
        let todayTags = BackgroundBadgeTargets.tags(
            on: DayBoundary.logicalDate(for: Date()))
        func inScope(_ item: LinkItem) -> Bool {
todayTags.includes(tags: item.tagNames)
        }
        let siteCount = badgeCountMode == "none" ? 0 : linkStore.items.filter { item in
            item.isArchived != true && !item.isOptionalSite && inScope(item)
                && !item.isDoneToday && !item.isSkippedToday
                && (badgeCountMode == "incomplete"
                    || !(item.lastOpenedAt.map {
                        DayBoundary.isSameLogicalDay($0, Date())
                    } ?? false))
        }.count
        let taskCount = badgeCountMode == "none" ? 0 : taskStore.targetCards().filter {
            $0.isRemainingToday
                && todayTags.includes(tags: $0.effective.tags)
        }.count
        diagnostic.stageEnd(
            "バッジ件数計算",
            counts: "サイト=\(siteCount) タスク=\(taskCount)"
                + " 件数=\(siteCount + taskCount)")
        diagnostic.stageStart(
            "バッジ設定",
            counts: "件数=\(siteCount + taskCount)")
        do {
            try await UNUserNotificationCenter.current()
                .setBadgeCount(siteCount + taskCount)
            diagnostic.stageEnd(
                "バッジ設定",
                counts: "件数=\(siteCount + taskCount)")
        } catch {
            diagnostic.fail(
                stage: "バッジ設定",
                reason: BackgroundDiagnostic.reasonCode(for: error),
                counts: "件数=\(siteCount + taskCount)")
        }
        diagnostic.stageStart("バッジ記録")
        SurfaceActionReconciler.recordBadge(
            count: siteCount + taskCount,
            entryIDs: badgeCountMode == "none" ? []
                : linkStore.items.filter { item in
                    item.isArchived != true && !item.isOptionalSite && inScope(item)
                        && !item.isDoneToday && !item.isSkippedToday
                        && (badgeCountMode == "incomplete"
                            || !(item.lastOpenedAt.map {
                                DayBoundary.isSameLogicalDay($0, Date())
                            } ?? false))
                }.map { "site-\($0.id.uuidString)" }
                + taskStore.targetCards().filter {
                    $0.isRemainingToday
                        && todayTags.includes(tags: $0.effective.tags)
                }.map { "task-\($0.id.uuidString)" }
        )
        diagnostic.stageEnd("バッジ記録")

        // Widget snapshot
        publishWidgetSnapshot(
            linkStore: linkStore, taskStore: taskStore,
            diagnostic: diagnostic)

        // Watch snapshot (silent when no Watch app is installed)
        diagnostic.stageStart("Watch発行")
        BackgroundWatchPublisher.publish(
            linkStore: linkStore, taskStore: taskStore,
            diagnostic: diagnostic)
        diagnostic.stageEnd("Watch発行")

        // Live Activities. The Pomodoro reconciliation goes
        // through the one coordinator (current phase saved,
        // next-phase notification, ambient, Live Activity,
        // widget timelines force-reloaded when the phase
        // rolled over). The Watch snapshot above already
        // carries the current Pomodoro state, so the
        // coordinator does not publish it again.
        RemainingNotificationSettings.migrateMasterEnabledIfNeeded()
        diagnostic.stageStart("LiveActivity同期")
        diagnostic.stageStart("LiveActivityポモドーロ同期")
        await PomodoroSyncCoordinator.reconcileAndWait(
            source: "背景ホーム画面更新", forceSync: true,
            publishWatch: false)
        diagnostic.stageEnd("LiveActivityポモドーロ同期")
        diagnostic.stageStart("LiveActivity開始中同期")
        await StartedEntryLiveActivityActionHandler.syncCurrentStoredAndWait()
        diagnostic.stageEnd("LiveActivity開始中同期")
        diagnostic.stageEnd("LiveActivity同期")

        // Notifications
        await BackgroundNotificationUpdater.rebuild(
            linkStore: linkStore, taskStore: taskStore,
            diagnostic: diagnostic)
        diagnostic.finish()
    }

    private static func publishWidgetSnapshot(
        linkStore: LinkStore, taskStore: TaskStore,
        diagnostic: BackgroundDiagnosticRun? = nil
    ) -> Bool {
        diagnostic?.stageStart("ウィジェット用データ作成")
        let widgetPhoto = StoredJSON.loadStringEncoded(SurfacePhotoSettings.self, raw: AppSettings.string(.widgetPhotoSettings))?.normalized ?? SurfacePhotoSettings()
        let liveActivityPhoto = StoredJSON.loadStringEncoded(SurfacePhotoSettings.self, raw: AppSettings.string(.liveActivityPhotoSettings))?.normalized ?? SurfacePhotoSettings()
        SurfacePhotoLocalStore.syncToAppGroup(
            widget: widgetPhoto, liveActivity: liveActivityPhoto)

        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        let calendar = Calendar.current
        let sortMode = AppSettings.string(.sortMode)
        func sortedSites(_ pool: [LinkItem]) -> [LinkItem] {
            LinkItem.sortedForList(
                pool, mode: sortMode,
                manualOrder: Dictionary(
                    uniqueKeysWithValues:
                        linkStore.sortedItems.enumerated()
                            .map { ($1.id, $0) }))
        }

        // Today's finished count and target total for the
        // fixed-text %6 / %7 values, recomputed exactly like
        // the screen does so the two snapshot paths agree.
        let storedDayRecords = CoreDatabase.loadDayRecords()
        let todayRecordForCounts = DayRecordRefresher.refreshed(
            existing: storedDayRecords,
            items: linkStore.items,
            taskCards: taskStore.targetCards(),
            occurrences: taskStore.occurrences,
            badgeTags: BackgroundBadgeTargets.tags(on: logicalToday)
        )[DayRecordRefresher.dayKey(forLogicalDay: logicalToday)]

        var days: [PhoneWidgetDay] = []
        for offset in 0...7 {
            guard let logicalDay = calendar.date(
                byAdding: .day, value: offset, to: logicalToday) else { continue }
            let badgeTags = BackgroundBadgeTargets.tags(on: logicalDay)
            func inScope(_ item: LinkItem) -> Bool {
                badgeTags.includes(tags: item.tagNames)
            }
            var entries: [PhoneWidgetEntry] = []
            if offset == 0 {
                for card in taskStore.visibleCards().filter(\.isRemainingToday) {
                    entries.append(PhoneWidgetEntry(
                        id: "task-\(card.id.uuidString)", kind: "task",
                        title: card.effective.text, memo: card.effective.memo,
                        tags: card.effective.tags, isOptional: false,
                        isTodayTarget: badgeTags.includes(tags: card.effective.tags),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: card.occurrence.startedAt,
                        estimateMinutes: card.effective.estimateMinutes,
                        startTimeText: card.effective.hasStartTime
                            ? card.effective.timeText : nil))
                }
            } else {
                for card in taskStore.visibleCards().filter({ card in
                    guard card.isPending else { return false }
                    if card.effective.autoExpires,
                       let deadline = card.effective.deadlineDate(
                           effectiveDay: card.occurrence.effectiveDay,
                           boundary: boundary),
                       deadline <= boundary.actualStart(ofLogicalDay: logicalDay) {
                        return false
                    }
                    return true
                }) {
                    entries.append(PhoneWidgetEntry(
                        id: "task-\(card.id.uuidString)", kind: "task",
                        title: card.effective.text, memo: card.effective.memo,
                        tags: card.effective.tags, isOptional: false,
                        isTodayTarget: badgeTags.includes(tags: card.effective.tags),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: card.occurrence.startedAt,
                        estimateMinutes: card.effective.estimateMinutes,
                        startTimeText: card.effective.hasStartTime
                            ? card.effective.timeText : nil))
                }
                for occurrence in taskStore.occurrences
                where occurrence.status == .pending
                    && occurrence.effectiveDay == logicalDay
                    && !entries.contains(where: {
                        $0.id == "task-\(occurrence.id.uuidString)"
                    }) {
                    // A real occurrence is shown with its
                    // display definition, so a future pending
                    // occurrence left behind by a deleted
                    // definition still appears instead of
                    // dropping out of the widget.
                    guard let definition = taskStore
                        .displayDefinition(for: occurrence)
                    else { continue }
                    let effective = EffectiveTaskValues(
                        definition: definition, occurrence: occurrence)
                    // A dateless task already carries over
                    // above; never add it again by anchor day.
                    guard effective.hasScheduledDate else { continue }
                    entries.append(PhoneWidgetEntry(
                        id: "task-\(occurrence.id.uuidString)", kind: "task",
                        title: effective.text, memo: effective.memo,
                        tags: effective.tags, isOptional: false,
                        isTodayTarget: badgeTags.includes(tags: effective.tags),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: occurrence.startedAt,
                        estimateMinutes: effective.estimateMinutes,
                        startTimeText: effective.hasStartTime
                            ? effective.timeText : nil))
                }
                // Scheduled repeat occurrences only: a one-off
                // task and a manually created occurrence are
                // real occurrences already added above, and a
                // manual occurrence does not stand in for the
                // scheduled one (with skipping while pending
                // off, both appear; with it on, the pending
                // manual occurrence blocks the scheduled one).
                for definition in taskStore.definitions where definition.generatesOccurrences
                    && definition.repeatKind != .once
                    && TaskStore.isScheduled(definition, on: logicalDay) {
                    let existing = taskStore.occurrences.first {
                        $0.definitionID == definition.id
                            && !$0.manuallyCreated
                            && calendar.startOfDay(for: $0.scheduledDay) == logicalDay
                    }
                    if let existing {
                        guard existing.status == .pending,
                              !entries.contains(where: {
                                  $0.id == "task-\(existing.id.uuidString)"
                              }) else { continue }
                        // The assumed-future pass below follows
                        // the current definition only; a real
                        // occurrence already here is shown with
                        // its display definition.
                        let effective = EffectiveTaskValues(
                            definition: taskStore.displayDefinition(
                                for: existing) ?? definition,
                            occurrence: existing)
                        entries.append(PhoneWidgetEntry(
                            id: "task-\(existing.id.uuidString)", kind: "task",
                            title: effective.text, memo: effective.memo,
                            tags: effective.tags, isOptional: false,
                            isTodayTarget: badgeTags.includes(tags: effective.tags),
                            isOptionalTodayScope: false, sortIndex: entries.count,
                            startedAt: existing.startedAt,
                            estimateMinutes: effective.estimateMinutes,
                            startTimeText: effective.hasStartTime
                                ? effective.timeText : nil))
                    } else if (definition.skippedScheduledDays ?? []).contains(where: {
                                  Calendar.current.startOfDay(for: $0) == logicalDay
                              }) {
                        continue
                    } else if definition.skipsNextIfPendingExists,
                              taskStore.hasPendingOccurrence(
                                forRepeatOriginID: definition.id) {
                        continue
                    } else {
                        entries.append(PhoneWidgetEntry(
                            id: "task-future-\(definition.id.uuidString)-\(Int(logicalDay.timeIntervalSince1970))",
                            kind: "task",
                            title: definition.text, memo: definition.memo,
                            tags: definition.tags, isOptional: false,
                            isTodayTarget: badgeTags.includes(tags: definition.tags),
                            isOptionalTodayScope: false, sortIndex: entries.count,
                            estimateMinutes: definition.estimateMinutes,
                            startTimeText: definition.hasStartTimeValue
                                ? definition.timeText : nil))
                    }
                }
            }
            let sitePool = linkStore.items.filter { item in
                item.isArchived != true
                    && (offset > 0 || (!item.isDoneToday && !item.isSkippedToday))
            }
            for item in sortedSites(sitePool) {
                entries.append(PhoneWidgetEntry(
                    id: "site-\(item.id.uuidString)", kind: "site",
                    title: item.title, memo: item.memo ?? "",
                    tags: item.tagNames, isOptional: item.isOptionalSite,
                    isTodayTarget: !item.isOptionalSite && inScope(item),
                    isOptionalTodayScope: item.isOptionalSite && inScope(item),
                    sortIndex: entries.count,
                    startedAt: offset == 0 && item.isStartedToday ? item.startedAt : nil,
                    estimateMinutes: item.estimateMinutes,
                    startTimeText: item.startTimeText,
                    scheduledStartAt: item.scheduledStart(
                        on: logicalDay, boundary: boundary)))
            }
            days.append(PhoneWidgetDay(
                logicalDay: logicalDay,
                validFrom: boundary.actualStart(ofLogicalDay: logicalDay),
                entries: taskStore.enrichWidgetEntries(
                    entries, logicalDay: logicalDay, boundary: boundary),
                doneCount: offset == 0
                    ? todayRecordForCounts?.doneCount : nil,
                targetCount: offset == 0
                    ? todayRecordForCounts?.targetCount : nil))
        }

        let rewardPoints = RewardPointsStore()
        let healthSteps = HealthStepsStore()
        let dayRecords = CoreDatabase.loadDayRecords()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let todayKey = formatter.string(from: calendar.startOfDay(for: logicalToday))
        let todayRecord = dayRecords[todayKey]

        for index in days.indices {
            days[index].entries = days[index].entries.map { entry in
                var entry = entry
                entry.isIncludedInAll =
                    linkStore.isShownInAll(tags: entry.tags)
                return entry
            }
        }
        var widgetDefaults = PhoneWidgetDefaults(
            tag: AppSettings.string(.widgetTag),
            scope: AppSettings.string(.widgetScope),
            includeOptional: AppSettings.bool(.widgetIncludeOptional),
            background: AppSettings.string(.widgetBackground),
            showCharacter: AppSettings.bool(.widgetShowCharacter),
            showRowBackground: AppSettings.bool(.widgetShowRowBackground),
            homeActionMode: AppSettings.string(.widgetHomeActionMode),
            lockActionMode: AppSettings.string(.widgetLockActionMode),
            widgetPhoto: widgetPhoto,
            liveActivityPhoto: liveActivityPhoto)
        widgetDefaults.fontSize = AppSettings.string(.widgetFontSize)
        widgetDefaults.textColor = AppSettings.string(.widgetTextColor)
        var snapshot = PhoneWidgetSnapshot(
            generatedAt: Date(),
            dayBoundaryMinutes: taskStore.dayBoundaryMinutes,
            tags: linkStore.categories.map {
                PhoneWidgetTag(name: $0, colorRaw: linkStore.tagColors[$0] ?? "",
                               kind: taskStore.isTaskTag($0) ? "task" : "normal")
            },
            days: days,
            defaults: widgetDefaults,
            themeID: rewardPoints.resolvedThemeID(),
            themeMode: rewardPoints.themeMode,
            selectedThemeID: rewardPoints.selectedThemeID,
            initialFreeThemeID: rewardPoints.initialFreeThemeID,
            unlockedThemeIDs: rewardPoints.unlockedIDs
                .filter { $0.hasPrefix("theme:") }.sorted(),
            specialBackgroundID: rewardPoints.specialBackgroundID,
            characterID: AppSettings.string(.character),
            accessoryID: AppSettings.string(.bearAccessory),
            themeColorRaw: AppSettings.string(.themeColor),
            pointsBalance: rewardPoints.balance,
            characterDisplayModeRaw: AppSettings.string(.characterDisplayMode),
            healthSteps: healthSteps.displaySnapshot(boundary: boundary),
            dailyNote: DailyNoteDisplaySnapshot(
                logicalDay: logicalToday,
                memo: todayRecord?.memo ?? "",
                photoFileName: todayRecord?.dailyPhotoFileName),
            appLockDisplayRaw: AppLockStore.currentConfig()
                .effectiveWidgetDisplay.rawValue
        )
        snapshot.scarfColor = AppSettings.string(.bearScarfColor)
        diagnostic?.stageEnd(
            "ウィジェット用データ作成",
            counts: "日数=\(snapshot.days.count)")
        return PhoneWidgetSync.publish(
            snapshot, diagnostic: diagnostic)
    }
}

// MARK: - Backup settings and writer (バックアップする（裏）)

/// One registered sync-copy destination. The name is required
/// and unique among destinations; the folder name is only the
/// chosen folder's last path component, kept for display.
/// Generations 0 means "same as the main backup". The last
/// sync time and failure stay on this device: they are not
/// part of a backup.
struct BackupSyncDestination: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var folderName: String
    var folderBookmark: Data
    var generations: Int
    var wifiOnly: Bool
    var isEnabled: Bool
    var lastSyncAt: Date?
    var lastSyncError: String?
}

/// Folder / generations / weekday settings for the background
/// backup. Unset folder means not configured: the Shortcut action
/// then does nothing. Only files this app created (the fixed name
/// pattern) are counted or pruned; other files in the folder are
/// never touched.
@MainActor
final class BackupSettingsStore: ObservableObject {
    static let shared = BackupSettingsStore()

    /// Generation counts offered for both the main backup
    /// and the sync copy, so the two pickers cannot drift.
    static let generationChoices = [1, 3, 5, 7, 14, 30, 60, 90]

    @Published private(set) var folderName: String?
    @Published var generations: Int {
        didSet {
            AppSettings.set(
                .int(min(max(generations, 1), 100)),
                for: .autoBackupGenerations)
        }
    }
    /// Calendar weekdays (1 = Sunday ... 7 = Saturday) on which the
    /// Shortcut action runs. Empty means it never runs from the
    /// Shortcut. The manual button ignores this.
    @Published var weekdays: Set<Int> {
        didSet {
            let cleaned = Set(weekdays.filter { (1...7).contains($0) })
            if cleaned != weekdays {
                // Assigning inside didSet does not re-trigger it.
                weekdays = cleaned
            }
            UserDefaults.standard.set(
                cleaned.sorted(),
                forKey: AppSettings.key(.autoBackupWeekdays))
            // Keep the old single-weekday key in step so an older
            // build still runs on one of the chosen days.
            if let first = cleaned.sorted().first {
                UserDefaults.standard.set(
                    first, forKey: "pocketLink.autoBackup.weekday")
            }
        }
    }

    func toggleWeekday(_ weekday: Int) {
        if weekdays.contains(weekday) {
            weekdays.remove(weekday)
        } else {
            weekdays.insert(weekday)
        }
    }
    @Published private(set) var isRunning = false
    @Published private(set) var lastSuccessAt: Date?
    @Published private(set) var lastError: String?
    /// Sync-copy destinations in execution order. Empty means
    /// sync copy does not run. The old single-destination
    /// settings are deliberately not carried over: this list
    /// starts empty and the user registers destinations again.
    @Published private(set) var syncDestinations:
        [BackupSyncDestination] {
        didSet {
            StoredJSON.save(
                syncDestinations,
                key: Self.syncDestinationsKey,
                defaults: .standard)
        }
    }

    static let syncDestinationsKey =
        "pocketLink.autoBackup.syncDestinations.v1"
    /// Include the in-app browser's cookies (login state) in
    /// backups. Defaults to off; the settings screen warns that
    /// a leaked file would let someone reuse the logins.
    @Published var includeCookies: Bool {
        didSet {
            AppSettings.set(
                .bool(includeCookies), for: .autoBackupIncludeCookies)
        }
    }
    /// Run the orphan cleanup automatically after a successful
    /// backup. Defaults to off; the cleanup itself decides
    /// whether it is allowed to delete anything.
    @Published var cleanupAfterBackup: Bool {
        didSet {
            AppSettings.set(
                .bool(cleanupAfterBackup),
                for: .autoBackupCleanupAfterBackup)
        }
    }
    /// How often a backup also carries every saved page
    /// (a full backup): never / every time / weekly /
    /// monthly / every N backups. Unset means never, so an
    /// existing install keeps its current behaviour until
    /// the user chooses otherwise.
    @Published var savedPagesFrequency: String {
        didSet {
            let valid = AppSettings.choices(
                .autoBackupSavedPagesFrequency)
                .contains { $0.value == savedPagesFrequency }
            if !valid {
                savedPagesFrequency = AppSettings.defaultString(
                    .autoBackupSavedPagesFrequency)
            }
            AppSettings.set(
                .string(savedPagesFrequency),
                for: .autoBackupSavedPagesFrequency)
        }
    }
    /// For the every-N-backups frequency: include saved
    /// pages once per this many successful backups (2...99).
    @Published var savedPagesEveryCount: Int {
        didSet {
            let clamped = min(max(savedPagesEveryCount, 2), 99)
            if clamped != savedPagesEveryCount {
                savedPagesEveryCount = clamped
            }
            AppSettings.set(
                .int(clamped),
                for: .autoBackupSavedPagesEveryCount)
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        folderName = defaults.string(forKey: "pocketLink.autoBackup.folderName")
        let storedGenerations = AppSettings.int(
            .autoBackupGenerations, defaults: defaults)
        generations = storedGenerations > 0
            ? min(storedGenerations, 100)
            : AppSettings.defaultInt(.autoBackupGenerations)
        if let stored = defaults.array(
            forKey: AppSettings.key(.autoBackupWeekdays))
            as? [Int] {
            weekdays = Set(stored.filter { (1...7).contains($0) })
        } else {
            // Carry over the old single-weekday setting.
            let storedWeekday = defaults.integer(
                forKey: "pocketLink.autoBackup.weekday")
            weekdays = [(1...7).contains(storedWeekday) ? storedWeekday : 1]
        }
        let lastSuccess = defaults.double(forKey: "pocketLink.autoBackup.lastSuccessAt")
        lastSuccessAt = lastSuccess > 0 ? Date(timeIntervalSince1970: lastSuccess) : nil
        lastError = defaults.string(forKey: "pocketLink.autoBackup.lastError")
        syncDestinations = StoredJSON.load(
            [BackupSyncDestination].self,
            key: Self.syncDestinationsKey,
            defaults: defaults) ?? []
        includeCookies = AppSettings.bool(
            .autoBackupIncludeCookies, defaults: defaults)
        cleanupAfterBackup = AppSettings.bool(
            .autoBackupCleanupAfterBackup, defaults: defaults)
        let storedFrequency = AppSettings.string(
            .autoBackupSavedPagesFrequency, defaults: defaults)
        savedPagesFrequency = AppSettings.choices(
            .autoBackupSavedPagesFrequency)
            .contains { $0.value == storedFrequency }
            ? storedFrequency
            : AppSettings.defaultString(
                .autoBackupSavedPagesFrequency)
        savedPagesEveryCount = min(max(AppSettings.int(
            .autoBackupSavedPagesEveryCount,
            defaults: defaults), 2), 99)
    }

    func effectiveSyncGenerations(
        for destination: BackupSyncDestination
    ) -> Int {
        destination.generations > 0
            ? destination.generations : generations
    }

    var isConfigured: Bool {
        UserDefaults.standard.data(forKey: "pocketLink.autoBackup.folderBookmark") != nil
    }

    /// Settings reset: folder, generations and weekdays return to
    /// their initial values. The last-success record stays.
    func resetSettings() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "pocketLink.autoBackup.folderBookmark")
        defaults.removeObject(forKey: "pocketLink.autoBackup.folderName")
        folderName = nil
        generations = AppSettings.resetInt(.autoBackupGenerations)
        weekdays = [1]
        lastError = nil
        defaults.removeObject(forKey: "pocketLink.autoBackup.lastError")
        // Every sync-copy destination goes, and so do the old
        // single-destination settings left from before the
        // multiple-destination form.
        syncDestinations = []
        defaults.removeObject(forKey: Self.syncDestinationsKey)
        for key in [
            "pocketLink.autoBackup.syncFolderBookmark",
            "pocketLink.autoBackup.syncFolderName",
            "pocketLink.autoBackup.syncGenerations",
            "pocketLink.autoBackup.syncWifiOnly",
            "pocketLink.autoBackup.lastSyncAt",
            "pocketLink.autoBackup.lastSyncError"
        ] {
            defaults.removeObject(forKey: key)
        }
        includeCookies = AppSettings.resetBool(
            .autoBackupIncludeCookies)
        cleanupAfterBackup = AppSettings.resetBool(
            .autoBackupCleanupAfterBackup)
        savedPagesFrequency = AppSettings.resetString(
            .autoBackupSavedPagesFrequency)
        savedPagesEveryCount = AppSettings.resetInt(
            .autoBackupSavedPagesEveryCount)
    }

    /// Applies main backup settings restored from a backup:
    /// generations and weekdays when written, and the
    /// destination folder when the file recorded one. A nil
    /// settings value (older backup) keeps everything as it
    /// is. Returns a notice when a restored folder could
    /// not be opened and was returned to unset.
    func importMainSettings(
        _ settings: BackupMainSettings?
    ) -> [String] {
        guard let settings else { return [] }
        if let value = settings.generations {
            generations = value
        }
        if let value = settings.weekdays {
            weekdays = Set(value)
        }
        guard settings.folderPresent else { return [] }
        return applyRestoredFolder(
            bookmark: settings.folderBookmark,
            name: settings.folderName,
            bookmarkKey: "pocketLink.autoBackup.folderBookmark",
            nameKey: "pocketLink.autoBackup.folderName",
            displayName: "バックアップ保存先フォルダ"
        ) { folderName = $0 }
    }

    /// Applies the sync-copy destinations restored from a
    /// backup. Nil (a backup written before destinations
    /// were recorded, including one carrying only the old
    /// single destination) keeps the current registrations;
    /// a written empty list replaces them with none. Each
    /// destination is kept only when its name is present and
    /// not already used by an earlier kept one and its
    /// folder can actually be opened on this device;
    /// dropped ones are reported by name (the folder name
    /// when the name itself is missing).
    func importSyncDestinations(
        _ settings: [BackupSyncDestinationSettings]?
    ) -> [String] {
        guard let settings else { return [] }
        var kept: [BackupSyncDestination] = []
        var notices: [String] = []
        for setting in settings {
            let name = setting.name.trimmingCharacters(
                in: .whitespacesAndNewlines)
            let displayName = name.isEmpty
                ? setting.folderName : name
            guard !name.isEmpty else {
                notices.append(
                    "同期コピー先「\(displayName)」は名前がないため登録しませんでした。")
                continue
            }
            guard !kept.contains(where: { $0.name == name })
            else {
                notices.append(
                    "同期コピー先「\(name)」は同じ名前の登録があるため登録しませんでした。")
                continue
            }
            guard let opened = Self.openedRestoredFolder(
                bookmark: setting.folderBookmark) else {
                notices.append(
                    "同期コピー先「\(name)」を開けなかったため登録しませんでした。選び直してください。")
                continue
            }
            kept.append(BackupSyncDestination(
                id: UUID(),
                name: name,
                folderName: setting.folderName.isEmpty
                    ? opened.folder.lastPathComponent
                    : setting.folderName,
                folderBookmark: opened.bookmark,
                generations: min(
                    max(setting.generations ?? 0, 0), 100),
                wifiOnly: setting.wifiOnly ?? true,
                isEnabled: setting.isEnabled ?? true,
                lastSyncAt: nil,
                lastSyncError: nil))
        }
        syncDestinations = kept
        return notices
    }

    /// A restored folder is judged only by whether it can
    /// actually be opened on this device — never by which
    /// device wrote the backup. Returns the folder and the
    /// bookmark to store (refreshed when stale), or nil when
    /// it cannot be opened. Nothing is created at a place
    /// that cannot be opened.
    private static func openedRestoredFolder(
        bookmark: Data?
    ) -> (folder: URL, bookmark: Data)? {
        guard let bookmark else { return nil }
        var isStale = false
        guard let folder = try? URL(
            resolvingBookmarkData: bookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale) else {
            return nil
        }
        let accessing = folder.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                folder.stopAccessingSecurityScopedResource()
            }
        }
        var isDirectory: ObjCBool = false
        let opens = FileManager.default.fileExists(
            atPath: folder.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
            && (try? FileManager.default.contentsOfDirectory(
                atPath: folder.path)) != nil
        guard opens else { return nil }
        var storedBookmark = bookmark
        if isStale,
           let refreshed = try? folder.bookmarkData(
               options: .minimalBookmark,
               includingResourceValuesForKeys: nil,
               relativeTo: nil) {
            storedBookmark = refreshed
        }
        return (folder, storedBookmark)
    }

    /// Applies a restored main folder: when it opens it is
    /// kept quietly; when it does not, it returns to unset
    /// and the user is told to choose again. A written "no
    /// folder" (both nil) simply unsets it.
    private func applyRestoredFolder(
        bookmark: Data?,
        name: String?,
        bookmarkKey: String,
        nameKey: String,
        displayName: String,
        setName: (String?) -> Void
    ) -> [String] {
        let defaults = UserDefaults.standard
        func unset() {
            defaults.removeObject(forKey: bookmarkKey)
            defaults.removeObject(forKey: nameKey)
            setName(nil)
        }
        guard bookmark != nil else {
            unset()
            // A name without a bookmark cannot be opened.
            return name == nil ? [] : [
                "\(displayName)を開けなかったため未設定に戻しました。選び直してください。"
            ]
        }
        guard let opened = Self.openedRestoredFolder(
            bookmark: bookmark) else {
            unset()
            return [
                "\(displayName)を開けなかったため未設定に戻しました。選び直してください。"
            ]
        }
        defaults.set(opened.bookmark, forKey: bookmarkKey)
        let storedName = name ?? opened.folder.lastPathComponent
        defaults.set(storedName, forKey: nameKey)
        setName(storedName)
        return []
    }

    /// Applies the include-cookies setting restored from a
    /// backup. A nil value (older backup) keeps the current
    /// value, which is off unless turned on here.
    func importIncludeCookies(_ include: Bool?) {
        if let include {
            includeCookies = include
        }
    }

    /// Applies the cleanup-after-backup setting restored
    /// from a backup. A nil value (older backup) keeps the
    /// current value.
    func importCleanupAfterBackup(_ value: Bool?) {
        if let value {
            cleanupAfterBackup = value
        }
    }

    /// Applies the saved-page frequency restored from a
    /// backup, like the other single backup settings: a
    /// field the file does not carry (older backup) keeps
    /// the current value. Called only when the restore
    /// applies the appearance / behaviour settings, never
    /// on an add-only restore.
    func importSavedPagesFrequency(
        frequency: String?, everyCount: Int?
    ) {
        if let frequency {
            savedPagesFrequency = frequency
        }
        if let everyCount {
            savedPagesEveryCount = everyCount
        }
    }

    // MARK: Saved-page inclusion frequency

    /// Records of the last successful backup that included
    /// saved pages, for the weekly / monthly / every-N
    /// decisions. Device-local bookkeeping, not a setting:
    /// it is not in the backup and settings reset keeps it.
    private enum SavedPagesRecord {
        static let weekStartKey =
            "pocketLink.autoBackup.savedPages.lastWeekStart"
        static let monthKey =
            "pocketLink.autoBackup.savedPages.lastMonth"
        static let countSinceKey =
            "pocketLink.autoBackup.savedPages.countSinceIncluded"
    }

    /// Start of the Sunday-first week containing `date`.
    static func weekStart(for date: Date) -> Date {
        var calendar = Calendar.current
        calendar.firstWeekday = 1 // Sunday
        return calendar.dateInterval(
            of: .weekOfYear, for: date)?.start
            ?? calendar.startOfDay(for: date)
    }

    static func monthKey(for date: Date) -> String {
        let parts = Calendar.current.dateComponents(
            [.year, .month], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)"
    }

    /// Whether a backup run at `date` includes saved pages
    /// under the frequency setting. The manual
    /// 「保存ページも含めてバックアップ」 button forces it
    /// regardless of the setting.
    func shouldIncludeSavedPages(
        at date: Date, forced: Bool
    ) -> Bool {
        if forced { return true }
        let defaults = UserDefaults.standard
        switch savedPagesFrequency {
        case "everyTime":
            return true
        case "weekly":
            // Once per Sunday-first week, at that week's
            // first backup.
            let last = defaults.double(
                forKey: SavedPagesRecord.weekStartKey)
            return last <= 0
                || Date(timeIntervalSince1970: last)
                    < Self.weekStart(for: date)
        case "monthly":
            return defaults.string(
                forKey: SavedPagesRecord.monthKey)
                != Self.monthKey(for: date)
        case "everyCount":
            // Once per N successful backups: the Nth one
            // since the last inclusion carries the pages.
            let since = defaults.integer(
                forKey: SavedPagesRecord.countSinceKey)
            return since + 1 >= savedPagesEveryCount
        default: // "never"
            return false
        }
    }

    /// Records a successful backup for the frequency
    /// decisions. Only successes are recorded: a failed
    /// backup neither counts toward every-N nor marks its
    /// week / month as done. A backup that included saved
    /// pages (including the forced manual one) resets all
    /// three records.
    func recordSuccessfulBackup(
        includedSavedPages: Bool, at date: Date
    ) {
        let defaults = UserDefaults.standard
        if includedSavedPages {
            defaults.set(
                Self.weekStart(for: date).timeIntervalSince1970,
                forKey: SavedPagesRecord.weekStartKey)
            defaults.set(
                Self.monthKey(for: date),
                forKey: SavedPagesRecord.monthKey)
            defaults.set(
                0, forKey: SavedPagesRecord.countSinceKey)
        } else {
            defaults.set(
                defaults.integer(
                    forKey: SavedPagesRecord.countSinceKey) + 1,
                forKey: SavedPagesRecord.countSinceKey)
        }
    }

    // MARK: Sync-copy destinations

    /// Why a destination name cannot be saved, or nil when
    /// it can. The name is required; an empty name and a
    /// name another destination already uses are both
    /// errors, never silently replaced.
    func syncDestinationNameError(
        _ name: String, excluding id: UUID? = nil
    ) -> String? {
        let trimmed = name.trimmingCharacters(
            in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "名前を入れてください。"
        }
        if syncDestinations.contains(where: {
            $0.id != id && $0.name == trimmed
        }) {
            return "同じ名前の同期コピー先があります。"
        }
        return nil
    }

    /// Registers a destination for the chosen folder with
    /// the initial values: generations the same as the main
    /// backup, Wi-Fi only on, switch on. The same folder may
    /// be registered more than once, and may be the main
    /// backup folder; only the name must be new. Returns an
    /// error message when nothing was registered.
    func addSyncDestination(name: String, folder url: URL) -> String? {
        if let error = syncDestinationNameError(name) {
            return error
        }
        do {
            let bookmark = try Self.folderBookmark(for: url)
            syncDestinations.append(BackupSyncDestination(
                id: UUID(),
                name: name.trimmingCharacters(
                    in: .whitespacesAndNewlines),
                folderName: url.lastPathComponent,
                folderBookmark: bookmark,
                generations: 0,
                wifiOnly: true,
                isEnabled: true,
                lastSyncAt: nil,
                lastSyncError: nil))
            return nil
        } catch {
            return "同期コピー先フォルダを記録できませんでした。"
        }
    }

    /// Renames a destination. Returns an error message when
    /// the name was not saved.
    func renameSyncDestination(
        id: UUID, name: String
    ) -> String? {
        if let error = syncDestinationNameError(
            name, excluding: id) {
            return error
        }
        updateSyncDestination(id: id) {
            $0.name = name.trimmingCharacters(
                in: .whitespacesAndNewlines)
        }
        return nil
    }

    /// Points a destination at another folder. The name is
    /// kept as it is. Returns an error message when the
    /// folder was not recorded.
    func setSyncDestinationFolder(
        id: UUID, folder url: URL
    ) -> String? {
        do {
            let bookmark = try Self.folderBookmark(for: url)
            updateSyncDestination(id: id) {
                $0.folderName = url.lastPathComponent
                $0.folderBookmark = bookmark
                $0.lastSyncError = nil
            }
            return nil
        } catch {
            return "同期コピー先フォルダを記録できませんでした。"
        }
    }

    /// Removes a registration only; files in the folder are
    /// never touched.
    func removeSyncDestination(id: UUID) {
        syncDestinations.removeAll { $0.id == id }
    }

    /// The list order is the execution order.
    func moveSyncDestinations(
        fromOffsets: IndexSet, toOffset: Int
    ) {
        syncDestinations.move(
            fromOffsets: fromOffsets, toOffset: toOffset)
    }

    func updateSyncDestination(
        id: UUID,
        _ change: (inout BackupSyncDestination) -> Void
    ) {
        guard let index = syncDestinations.firstIndex(
            where: { $0.id == id }) else { return }
        var destination = syncDestinations[index]
        change(&destination)
        destination.generations = min(
            max(destination.generations, 0), 100)
        syncDestinations[index] = destination
    }

    /// The security-scoped bookmark for a folder the user
    /// just chose, shared by the main folder and every
    /// sync-copy destination.
    private static func folderBookmark(
        for url: URL
    ) throws -> Data {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil)
    }

    func setFolder(_ url: URL) {
        do {
            let bookmark = try Self.folderBookmark(for: url)
            UserDefaults.standard.set(
                bookmark, forKey: "pocketLink.autoBackup.folderBookmark")
            UserDefaults.standard.set(
                url.lastPathComponent, forKey: "pocketLink.autoBackup.folderName")
            folderName = url.lastPathComponent
            lastError = nil
            UserDefaults.standard.removeObject(forKey: "pocketLink.autoBackup.lastError")
        } catch {
            recordError("保存先フォルダを記録できませんでした。")
        }
    }

    /// Runs the backup. With `respectWeekday` (the Shortcut action)
    /// it silently does nothing on other weekdays or when no folder
    /// is configured. The manual button passes false. Saved
    /// pages are included when the frequency setting says so
    /// for this run, or always when
    /// `forceIncludeSavedPages` is set (the manual
    /// 「保存ページも含めてバックアップ」 button). Every
    /// backup is a ZIP; one without saved pages carries
    /// only the backup JSON and its catalogue inside.
    func run(
        respectWeekday: Bool,
        forceIncludeSavedPages: Bool = false,
        caller: BackgroundDiagnosticCaller = .screen
    ) async {
        // The same backup process serves the screen button
        // and the background entrance; only the background
        // entrance records into the background log.
        let diagnostic = BackgroundDiagnosticRun(
            entrance: "バックアップ", caller: caller)
        guard !isRunning else {
            diagnostic.skip(stage: "判定", reason: "実行中")
            return
        }
        if respectWeekday {
            guard isConfigured else {
                diagnostic.skip(
                    stage: "判定", reason: "保存先未設定")
                return
            }
            let today = Calendar.current.component(.weekday, from: Date())
            guard weekdays.contains(today) else {
                diagnostic.skip(
                    stage: "判定", reason: "対象曜日でない")
                return
            }
        }
        guard isConfigured else {
            diagnostic.skip(stage: "判定", reason: "保存先未設定")
            recordError("保存先フォルダが未設定です。")
            return
        }
        if StartupGuard.blocksDerivedRebuild {
            // Never create a near-empty backup generation
            // (and prune an older good one) while centre
            // data cannot be read.
            diagnostic.skip(
                stage: "判定", reason: "保存データを読めない")
            if !respectWeekday {
                recordError(
                    "保存データを読めていないため、バックアップを止めました。")
            }
            return
        }
        diagnostic.stage("判定")
        isRunning = true
        defer { isRunning = false }
        let runDate = Date()
        let includeSavedPages = shouldIncludeSavedPages(
            at: runDate, forced: forceIncludeSavedPages)
        do {
            // 保存待ち travels in every ZIP, saved-page
            // bodies or not; an empty queue is recorded
            // as an empty array, never left unrecorded.
            // Sites come from the stored data the backup
            // itself is built from, so each entry carries
            // its site's registered URL for the restore
            // mapping.
            let linkData = CoreDatabase.loadLinkData()
            diagnostic.stage(
                "ZIP作成", result: "開始",
                counts: "保存ページ含む=\(includeSavedPages ? 1 : 0)")
            let zipURL = try await CombinedBackupBuilder
                .makeBackupZipFile(
                    includeSavedPages: includeSavedPages,
                    date: runDate,
                    pendingSavedPages: SavedPagePendingStore
                        .backupEntries(
                            sites: linkData.items
                                + linkData
                                    .deletionPendingItems),
                    novelExtractionJobs:
                        NovelExtractionQueueStore
                            .backupJobs(
                                sites: linkData.items
                                    + linkData
                                        .deletionPendingItems),
                    novelExtractionFailures:
                        NovelExtractionQueueStore
                            .backupFailures(
                                sites: linkData.items
                                    + linkData
                                        .deletionPendingItems))
            defer { try? FileManager.default.removeItem(at: zipURL) }
            diagnostic.stage("ZIP作成")
            diagnostic.stage("書き込みと世代整理", result: "開始")
            try writeAndPrune(
                zipURL: zipURL,
                includeSavedPages: includeSavedPages,
                date: runDate)
            // Only a successful backup counts toward the
            // saved-page frequency.
            recordSuccessfulBackup(
                includedSavedPages: includeSavedPages,
                at: runDate)
            lastSuccessAt = Date()
            lastError = nil
            UserDefaults.standard.set(
                lastSuccessAt!.timeIntervalSince1970,
                forKey: "pocketLink.autoBackup.lastSuccessAt")
            UserDefaults.standard.removeObject(forKey: "pocketLink.autoBackup.lastError")
            diagnostic.stage(
                "書き込みと世代整理",
                counts: "世代数=\(generations)")
        } catch {
            diagnostic.fail(
                stage: "ZIP作成/書き込み",
                reason: BackgroundDiagnostic.reasonCode(for: error))
            recordError(error.localizedDescription)
            return
        }
        // Count the backup reminder from this backup right away,
        // so the old schedule does not fire before the app is
        // opened again. Only that one notification is rebuilt.
        await ReminderStore().rescheduleBackupReminder()
        diagnostic.stage("リマインダー再予約")
        // Sync copy runs only after the main backup succeeded.
        // Its failure never turns the backup itself into a failure.
        await runSyncCopyIfNeeded(diagnostic: diagnostic)
        // Automatic orphan cleanup also runs only after the
        // backup succeeded (manual and Shortcut alike, since
        // both come through here) and only when the setting is
        // on. It handles its own failures, so it can never turn
        // the backup itself into a failure.
        if cleanupAfterBackup {
            diagnostic.stage("自動お掃除", result: "開始")
            OrphanCleanup.runAutomaticAfterBackupIfAllowed()
            diagnostic.stage("自動お掃除")
            // Cleanup targets may have disappeared, so reminder
            // conditions are judged again. In the foreground
            // ContentView refreshes from its live stores;
            // in the background the stored-data rebuild does it.
            if UIApplication.shared.applicationState == .active {
                NotificationCenter.default.post(
                    name: Notification.Name(
                        "pocketLink.notificationsChanged"),
                    object: nil)
            } else {
                await BackgroundNotificationUpdater.rebuild(
                    linkStore: LinkStore(),
                    taskStore: TaskStore(generateOnInit: false),
                    diagnostic: diagnostic)
            }
        }
        diagnostic.finish(
            counts: "保存ページ含む=\(includeSavedPages ? 1 : 0)")
    }

    /// Copies to every registered destination in list
    /// order, inside this same backup run. One destination
    /// failing (or being off, or Wi-Fi only while not on
    /// Wi-Fi) never stops the rest, and never turns the
    /// main backup into a failure. The diagnostic carries
    /// the destination number in execution order and its
    /// own elapsed time; names and folder names stay out.
    private func runSyncCopyIfNeeded(
        diagnostic: BackgroundDiagnosticRun
    ) async {
        guard !syncDestinations.isEmpty else {
            diagnostic.skip(
                stage: "同期コピー", reason: "同期先未設定")
            return
        }
        var isWiFi: Bool?
        for (index, destination) in syncDestinations.enumerated() {
            let number = index + 1
            let startedAt = Date()
            func elapsedText() -> String {
                String(
                    format: "%.1f",
                    Date().timeIntervalSince(startedAt))
            }
            guard destination.isEnabled else {
                diagnostic.skip(
                    stage: "同期コピー", reason: "オフ",
                    counts: "コピー先=\(number) 所要=\(elapsedText())秒")
                continue
            }
            if destination.wifiOnly {
                if isWiFi == nil {
                    isWiFi = await BackgroundSiteChecker
                        .currentIsWiFi()
                }
                if isWiFi != true {
                    // Skipped this time; the next backup on
                    // Wi-Fi catches this destination up.
                    diagnostic.skip(
                        stage: "同期コピー",
                        reason: "Wi-Fiでない",
                        counts: "コピー先=\(number) 所要=\(elapsedText())秒")
                    continue
                }
            }
            let generations = effectiveSyncGenerations(
                for: destination)
            diagnostic.stage(
                "同期コピー", result: "開始",
                counts: "コピー先=\(number) 世代数=\(generations)")
            do {
                try syncCopy(to: destination)
                updateSyncDestination(id: destination.id) {
                    $0.lastSyncAt = Date()
                    $0.lastSyncError = nil
                }
                diagnostic.stage(
                    "同期コピー",
                    counts: "コピー先=\(number) 世代数=\(generations) 所要=\(elapsedText())秒")
            } catch {
                diagnostic.fail(
                    stage: "同期コピー",
                    reason: BackgroundDiagnostic.reasonCode(
                        for: error),
                    counts: "コピー先=\(number) 所要=\(elapsedText())秒")
                updateSyncDestination(id: destination.id) {
                    $0.lastSyncError = error.localizedDescription
                }
            }
        }
    }

    /// Resolves a stored folder bookmark, refreshing it
    /// through `onRefresh` when it has gone stale. Shared by
    /// the main folder and every sync-copy destination.
    private func resolveFolder(
        bookmark: Data,
        onRefresh: (Data) -> Void
    ) throws -> URL {
        var isStale = false
        let folder = try URL(
            resolvingBookmarkData: bookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale)
        if isStale,
           let refreshed = try? folder.bookmarkData(
               options: .minimalBookmark,
               includingResourceValuesForKeys: nil,
               relativeTo: nil) {
            onRefresh(refreshed)
        }
        return folder
    }

    private func resolveFolder(bookmarkKey: String) throws -> URL {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else {
            throw BackupError.folderNotConfigured
        }
        return try resolveFolder(bookmark: bookmark) {
            UserDefaults.standard.set($0, forKey: bookmarkKey)
        }
    }

    /// Mirrors this app's backup files from the backup folder
    /// to one sync-copy destination, keeping that
    /// destination's number of generations. Only files
    /// matching the fixed name pattern are copied or
    /// deleted; anything else in either folder is left
    /// alone. Every destination goes through this one path.
    private func syncCopy(
        to destination: BackupSyncDestination
    ) throws {
        let source = try resolveFolder(
            bookmarkKey: "pocketLink.autoBackup.folderBookmark")
        let destinationFolder = try resolveFolder(
            bookmark: destination.folderBookmark
        ) { refreshed in
            updateSyncDestination(id: destination.id) {
                $0.folderBookmark = refreshed
            }
        }
        let sourceAccess = source.startAccessingSecurityScopedResource()
        defer { if sourceAccess { source.stopAccessingSecurityScopedResource() } }
        let destinationAccess = destinationFolder.startAccessingSecurityScopedResource()
        defer {
            if destinationAccess {
                destinationFolder.stopAccessingSecurityScopedResource()
            }
        }
        let fileManager = FileManager.default
        let sourceNames = try fileManager.contentsOfDirectory(atPath: source.path)
        let desired = Array(sourceNames.filter(Self.isBackupFileName)
            .sorted(by: >).prefix(max(
                1, effectiveSyncGenerations(for: destination))))
        let desiredSet = Set(desired)
        for name in desired {
            let from = source.appendingPathComponent(name)
            let to = destinationFolder.appendingPathComponent(name)
            let sourceSize = (try? fileManager.attributesOfItem(
                atPath: from.path))?[.size] as? NSNumber
            let destinationSize = (try? fileManager.attributesOfItem(
                atPath: to.path))?[.size] as? NSNumber
            if let sourceSize, let destinationSize,
               sourceSize == destinationSize {
                continue
            }
            let temporary = destinationFolder.appendingPathComponent(
                ".mainichi-chotto-backup-\(UUID().uuidString).tmp")
            do {
                try fileManager.copyItem(at: from, to: temporary)
                if fileManager.fileExists(atPath: to.path) {
                    try fileManager.removeItem(at: to)
                }
                try fileManager.moveItem(at: temporary, to: to)
            } catch {
                try? fileManager.removeItem(at: temporary)
                throw error
            }
        }
        let destinationNames = (try? fileManager.contentsOfDirectory(
            atPath: destinationFolder.path)) ?? []
        for name in destinationNames.filter(Self.isBackupFileName)
        where !desiredSet.contains(name) {
            try? fileManager.removeItem(
                at: destinationFolder.appendingPathComponent(name))
        }
    }

    private func recordError(_ message: String) {
        lastError = message
        UserDefaults.standard.set(message, forKey: "pocketLink.autoBackup.lastError")
    }

    static let fileNamePrefix = "mainichi-chotto-backup-"

    static func isBackupFileName(_ name: String) -> Bool {
        // mainichi-chotto-backup-yyyyMMdd-HHmmss.zip
        // mainichi-chotto-backup-yyyyMMdd-HHmmss-full.zip
        // (saved pages included; the name is only a label,
        // restore decides from the catalogue inside)
        // Older backups: ...-yyyyMMdd-HHmmss.json
        // Generations are counted and pruned across all of
        // these together, saved pages or not.
        guard name.hasPrefix(fileNamePrefix) else {
            return false
        }
        var middle = name.dropFirst(fileNamePrefix.count)
        if middle.hasSuffix(".zip") {
            middle = middle.dropLast(4)
            if middle.hasSuffix("-full") {
                middle = middle.dropLast(5)
            }
        } else if middle.hasSuffix(".json") {
            middle = middle.dropLast(5)
        } else {
            return false
        }
        let parts = middle.split(separator: "-")
        guard parts.count == 2, parts[0].count == 8, parts[1].count == 6 else {
            return false
        }
        return parts.allSatisfy { $0.allSatisfy(\.isNumber) }
    }

    private func writeAndPrune(
        zipURL: URL, includeSavedPages: Bool, date: Date
    ) throws {
        // Refreshes the bookmark while it can still be
        // reached, through the shared resolver.
        let folder = try resolveFolder(
            bookmarkKey: "pocketLink.autoBackup.folderBookmark")
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let fileName = Self.fileNamePrefix
            + formatter.string(from: date)
            + (includeSavedPages ? "-full" : "") + ".zip"
        let destination = folder.appendingPathComponent(fileName)
        // Copy to a temporary name first, then rename, so a killed
        // app never leaves a half-written backup under the real name.
        let temporary = folder.appendingPathComponent(
            ".mainichi-chotto-backup-\(UUID().uuidString).tmp")
        do {
            try FileManager.default.copyItem(
                at: zipURL, to: temporary)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }

        // Prune only after the new file exists, and only files this
        // app created. Changing the generations setting alone never
        // deletes anything; pruning happens here, on the next backup.
        let names = (try? FileManager.default.contentsOfDirectory(
            atPath: folder.path)) ?? []
        let backups = names.filter(Self.isBackupFileName).sorted(by: >)
        for name in backups.dropFirst(max(1, generations)) {
            try? FileManager.default.removeItem(
                at: folder.appendingPathComponent(name))
        }
    }

    enum BackupError: LocalizedError {
        case folderNotConfigured
        case dataUnavailable
        var errorDescription: String? {
            switch self {
            case .folderNotConfigured:
                return "保存先フォルダが未設定です。"
            case .dataUnavailable:
                return "保存データを読めていないため、バックアップを止めました。"
            }
        }
    }
}

/// The one combined-backup builder. The manual 全部 export, the
/// settings-only export and the automatic backup all go through
/// here, so they can never drift apart; eventually only the
/// backup remains. It reads stored data, so it also works without
/// the UI (locked, from a Shortcut automation). The screen passes
/// its live stores so in-memory state is what gets written; the
/// background passes nothing and fresh stores read the same
/// stored data.
@MainActor
enum CombinedBackupBuilder {
    /// Builds the backup ZIP at a temporary location and
    /// returns its URL; the caller moves it into the backup
    /// folder and removes the temporary file. The ZIP
    /// always carries `backup.json` and the saved-page
    /// catalogue (`manifest.json`); when
    /// `includeSavedPages` is set it also carries every
    /// saved page held at this moment (a full backup, no
    /// difference from the previous one), so this one file
    /// restores that moment. The ZIP itself is written off
    /// the main actor, streaming page by page, so a large
    /// full backup neither freezes the screen nor loads
    /// pages into memory.
    static func makeBackupZipFile(
        includeSavedPages: Bool,
        date: Date = Date(),
        linkStore: LinkStore? = nil,
        taskStore: TaskStore? = nil,
        reminderStore: ReminderStore? = nil,
        notificationStore: RemainingNotificationStore? = nil,
        rewardPoints: RewardPointsStore? = nil,
        healthSteps: HealthStepsStore? = nil,
        weatherTasks: WeatherTaskStore? = nil,
        // 保存待ち as the pending store holds it, in
        // backup form. The backup run passes the current
        // queue (an empty array when nothing is waiting,
        // which records exactly that); nil records
        // nothing, exactly like a backup written before
        // 保存待ち existed. The catalogue carries it
        // whether or not saved-page bodies are included.
        pendingSavedPages:
            [SavedPageBackupManifest.PendingSavedPage]? = nil,
        novelExtractionJobs:
            [SavedPageBackupManifest
                .NovelExtractionJob]? = nil,
        novelExtractionFailures:
            [SavedPageBackupManifest
                .NovelExtractionFailure]? = nil
    ) async throws -> URL {
        guard !StartupGuard.blocksDerivedRebuild else {
            throw BackupSettingsStore.BackupError.dataUnavailable
        }
        // A backup that silently drops unreadable data
        // would, restored in replace mode, delete it
        // for good. Stop instead: unreadable database
        // rows, the 過ごし方 list, and the notification
        // rules / time signals are user-made data.
        // Nil means the database itself could not be
        // judged; that is not a readable zero either.
        guard CoreDatabase.unreadableDataRowCount() == 0
        else {
            throw BackupSettingsStore.BackupError
                .dataUnavailable
        }
        guard !DayStyleStore.hasUnreadableStoredValue(),
              !RemainingNotificationSettings
                .hasUnreadableStoredValue
        else {
            throw BackupSettingsStore.BackupError
                .dataUnavailable
        }
        let combined = await makeCombinedBackup(
            linkStore: linkStore, taskStore: taskStore,
            reminderStore: reminderStore,
            notificationStore: notificationStore,
            rewardPoints: rewardPoints, healthSteps: healthSteps,
            weatherTasks: weatherTasks)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let backupJSON = try encoder.encode(combined)

        var pageFiles: [BackupArchiveFile.PageFile] = []
        if includeSavedPages {
            let sitesByID = Dictionary(
                (combined.links
                    + (combined.deletionPendingLinks ?? []))
                    .map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first })
            pageFiles = Self.backupPageFiles(
                infos: PageArchiveStore.backupPageInfos(),
                sitesByID: sitesByID)
        }
        let manifest = SavedPageBackupManifest(
            format: SavedPageBackupManifest.formatName,
            version: SavedPageBackupManifest.currentVersion,
            createdAt: date,
            appVersion: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleShortVersionString")
                as? String,
            appBuild: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleVersion") as? String,
            includesSavedPages: includeSavedPages,
            pages: pageFiles.map(\.page),
            pendingSavedPages: pendingSavedPages,
            novelExtractionJobs: novelExtractionJobs,
            novelExtractionFailures:
                novelExtractionFailures)
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "mainichi-chotto-backup-\(UUID().uuidString).zip")
        do {
            try await Task.detached(priority: .utility) {
                try BackupArchiveFile.write(
                    backupJSON: backupJSON, manifest: manifest,
                    pageFiles: pageFiles, to: destination)
            }.value
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return destination
    }

    /// Catalogue pages for a full backup. The same page
    /// held through several registrations (same
    /// normalized URL) is stored once: every registration
    /// keeps its own catalogue row, so a restore can hand
    /// the page to each restored site, but the rows share
    /// one archive entry under `saved-pages/shared/`.
    /// The body kept is the most recently saved copy;
    /// its saved date, validators and size are the ones
    /// recorded, while each row keeps its own
    /// first-saved date (never later than that copy).
    /// A page held through one registration keeps the
    /// older per-site entry name, so a backup without
    /// sharing looks exactly as it did before.
    private static func backupPageFiles(
        infos: [PageArchiveStore.BackupPageInfo],
        sitesByID: [UUID: LinkItem]
    ) -> [BackupArchiveFile.PageFile] {
        func normalized(
            _ info: PageArchiveStore.BackupPageInfo
        ) -> String {
            PageArchiveStore.normalizedPageKey(info.pageURL)
        }
        var groups: [String: [PageArchiveStore.BackupPageInfo]] = [:]
        for info in infos {
            groups[normalized(info), default: []].append(info)
        }
        // One entry name per normalized URL. File names
        // come from a hash of the URL, so two different
        // pages can in principle want the same shared
        // name; the later one (in normalized-URL order,
        // so the choice is stable) gets a numbered name
        // instead of silently sharing the wrong body.
        var entryByNormalized: [String: (
            archivePath: String, fileName: String,
            canonical: PageArchiveStore.BackupPageInfo)] = [:]
        var usedArchivePaths: Set<String> = []
        for key in groups.keys.sorted() {
            let group = groups[key] ?? []
            let canonical = group.sorted {
                if $0.savedAt != $1.savedAt {
                    return $0.savedAt > $1.savedAt
                }
                if $0.firstSavedAt != $1.firstSavedAt {
                    return $0.firstSavedAt < $1.firstSavedAt
                }
                return $0.siteID.uuidString
                    < $1.siteID.uuidString
            }.first ?? group[0]
            var fileName = canonical.fileName
            var archivePath = group.count > 1
                ? "saved-pages/shared/" + fileName
                : "saved-pages/" + canonical.siteID.uuidString
                    + "/" + fileName
            var suffix = 2
            while usedArchivePaths.contains(archivePath) {
                let base = (canonical.fileName as NSString)
                    .deletingPathExtension
                fileName = "\(base)-\(suffix).webarchive"
                archivePath = (archivePath as NSString)
                    .deletingLastPathComponent + "/" + fileName
                suffix += 1
            }
            usedArchivePaths.insert(archivePath)
            entryByNormalized[key] = (
                archivePath, fileName, canonical)
        }
        return infos.map { info in
            let key = normalized(info)
            // Every info is in its own group by
            // construction, so the entry always exists.
            let entry = entryByNormalized[key]!
            let site = sitesByID[info.siteID]
            return BackupArchiveFile.PageFile(
                page: SavedPageBackupManifest.Page(
                    siteID: info.siteID,
                    siteTitle: site?.title,
                    siteURLString: site?.urlString,
                    pageURLString: info.pageURL.absoluteString,
                    normalizedURL: key,
                    archivePath: entry.archivePath,
                    fileName: entry.fileName,
                    savedAt: entry.canonical.savedAt,
                    firstSavedAt: min(
                        info.firstSavedAt,
                        entry.canonical.savedAt),
                    etag: entry.canonical.etag,
                    lastModified: entry.canonical.lastModified,
                    byteCount: entry.canonical.byteCount,
                    hasArchive: entry.canonical.hasArchive,
                    novelTextPath: entry.canonical.novelTextURL
                        == nil ? nil
                        : (entry.archivePath as NSString)
                            .deletingPathExtension
                            + ".noveltext",
                    novelTextByteCount:
                        entry.canonical.novelTextURL == nil
                        ? nil
                        : entry.canonical.novelTextByteCount,
                    novelImages:
                        entry.canonical.novelTextURL == nil
                        ? nil
                        : entry.canonical.novelImages.map {
                            image in
                            SavedPageBackupManifest
                                .NovelImage(
                                    fileName: image.fileName,
                                    path: (entry.archivePath
                                        as NSString)
                                        .deletingPathExtension
                                        + "/" + image.fileName,
                                    byteCount:
                                        image.byteCount)
                        },
                    novelTitle: entry.canonical.novelTitle,
                    novelChapterHeading:
                        entry.canonical.novelChapterHeading,
                    novelPreviousURLString:
                        entry.canonical.novelPreviousURL,
                    novelNextURLString:
                        entry.canonical.novelNextURL,
                    sourceURLString: entry.canonical
                        .sourceURL?.absoluteString,
                    htmlFingerprint:
                        entry.canonical.htmlFingerprint,
                    novelTextFingerprint:
                        entry.canonical
                        .novelTextFingerprint,
                    sharedPartsDomain:
                        entry.canonical
                        .sharedPartsDomain),
                fileURL: entry.canonical.hasArchive
                    ? entry.canonical.archiveURL : nil,
                novelFileURL: entry.canonical.novelTextURL,
                novelImageFileURLs: Dictionary(
                    uniqueKeysWithValues:
                        entry.canonical.novelImages.map {
                            ($0.fileName, $0.url)
                        }))
        }
    }

    static func makeCombinedBackup(
        linkStore: LinkStore? = nil,
        taskStore: TaskStore? = nil,
        reminderStore: ReminderStore? = nil,
        notificationStore: RemainingNotificationStore? = nil,
        rewardPoints: RewardPointsStore? = nil,
        healthSteps: HealthStepsStore? = nil,
        weatherTasks: WeatherTaskStore? = nil
    ) async -> CombinedBackup {
        let defaults = UserDefaults.standard

        let linkStore = linkStore ?? LinkStore()
        let taskStore = taskStore ?? TaskStore()
        let reminderStore = reminderStore ?? ReminderStore()
        let notificationStore = notificationStore
            ?? RemainingNotificationStore()
        let rewardPoints = rewardPoints ?? RewardPointsStore()
        let healthSteps = healthSteps ?? HealthStepsStore()
        let weatherTasks = weatherTasks ?? WeatherTaskStore()
        let novelStore = NovelStore.shared
        // The shared novel store may predate the database
        // (created by a background entrance before the first
        // launch flow, or while a contradiction protected
        // the novel unit); align it before its positions are
        // written into the backup.
        novelStore.resyncFromDatabaseIfReadable()
        // Centre-data fields are filled here, explicitly,
        // from the same stores the rest of the backup comes
        // from, so the exported file never depends on the
        // encode-time safety net in ContentView. An empty
        // array below is the real value (none pending, no
        // deleted tags), not a placeholder: it stays
        // distinct from an older backup that never recorded
        // the field. Deleted tags stay nil only when the
        // database could not be read, so "none" is never
        // claimed for a database that was not seen.
        // Convert the umbrella tag choice before it is
        // written, so the backup carries the selected
        // tags themselves, not the old 「一番上」 form.
        weatherTasks.convertLegacyTaskTagIfNeeded(
            taskTagsInOrder: linkStore.categories.filter {
                taskStore.isTaskTag($0)
            })
        var taskBackup = taskStore.exportBackup()
        if taskBackup.definitionArchive == nil {
            // `exportBackup` embeds the archive (deleted
            // definitions, frozen versions and the photos
            // they and the occurrences' photo overrides
            // reference); this only guarantees it is present.
            taskBackup.definitionArchive =
                taskStore.exportDefinitionArchiveBackup()
        }
        let deletedTags = CoreDatabase.deletedTagsFromSnapshot()
        let notificationSettings = notificationStore.settings
        let dayPeriods = CoreDatabase.loadDayPeriods()

        // Unified list font size, derived from the legacy pair
        // when the migration has not run yet (e.g. a background
        // backup before the app was opened after updating).
        let storedListFontSize = AppSettings.string(.listFontSize)
        let backupListFontSize: String
        if ["standard", "large", "system"].contains(storedListFontSize) {
            backupListFontSize = storedListFontSize
        } else if AppSettings.string(.fontSizeMode) == "system" {
            backupListFontSize = "system"
        } else if AppSettings.string(.fontStyle) == "large" {
            backupListFontSize = "large"
        } else {
            backupListFontSize = "standard"
        }
        let backupFontStyle = AppSettings.string(.fontStyle) == "large"
            ? "standard" : AppSettings.string(.fontStyle)
        var backupWidgetDefaults = PhoneWidgetDefaults(
            tag: AppSettings.string(.widgetTag),
            scope: AppSettings.string(.widgetScope),
            includeOptional: AppSettings.bool(.widgetIncludeOptional),
            background: AppSettings.string(.widgetBackground),
            showCharacter: AppSettings.bool(.widgetShowCharacter),
            showRowBackground: AppSettings.bool(.widgetShowRowBackground),
            homeActionMode: AppSettings.string(.widgetHomeActionMode),
            lockActionMode: AppSettings.string(.widgetLockActionMode),
            widgetPhoto: StoredJSON.loadStringEncoded(SurfacePhotoSettings.self, raw: AppSettings.string(.widgetPhotoSettings))?.normalized ?? SurfacePhotoSettings(),
            liveActivityPhoto: StoredJSON.loadStringEncoded(SurfacePhotoSettings.self, raw: AppSettings.string(.liveActivityPhotoSettings))?.normalized ?? SurfacePhotoSettings())
        backupWidgetDefaults.fontSize =
            AppSettings.string(.widgetFontSize)
        backupWidgetDefaults.textColor =
            AppSettings.string(.widgetTextColor)
        let settings = SettingsBackup(
            displayMode: AppSettings.string(.displayMode),
            initialCategory: AppSettings.string(.initialCategory),
            globalCheckTiming: AppSettings.string(.checkTiming),
            sortMode: AppSettings.string(.sortMode),
            startupMode: AppSettings.string(.startupMode),
            reminders: reminderStore.items,
            signingEnabled: reminderStore.signingEnabled,
            signingHour: reminderStore.signingHour,
            signingMinute: reminderStore.signingMinute,
            shortcutName: reminderStore.shortcutName,
            categories: linkStore.categories,
            globalPageZoom: AppSettings.double(.globalPageZoom),
            swipeSwapped: AppSettings.bool(.swipeSwapped),
            badgeDaySelectionsByTag: StoredJSON.loadStringEncoded([String: DaySelection].self, raw: AppSettings.string(.badgeDaySelectionsByTag)),
            dayPeriodOverrides: dayPeriods,
            badgeCountMode: AppSettings.string(.badgeCountMode),
            tagDisplayOrder: BackgroundBadgeTargets.tagDisplayOrder(
                categories: linkStore.categories),
            tagColors: linkStore.tagColors,
            hiddenFromTagBarTags: Array(linkStore.hiddenFromTagBarTags).sorted(),
            excludedFromAllTags: Array(linkStore.excludedFromAllTags).sorted(),
            hideEmptyTags: AppSettings.bool(.hideEmptyTags),
            novelSettings: novelStore.settings,
            novelProgress: novelStore.progressByItem,
            novelEpisodeLists: novelStore.episodeListsByItem,
            novelEpisodeChains: novelStore.episodeChainsByItem,
            novelEpisodeChainStarts:
                novelStore.episodeChainStartsByItem,
            novelEpisodeChainEnds:
                novelStore.episodeChainEndsByItem,
            novelContentsRecords:
                CoreDatabase.loadAllNovelContentsRecords(),
            appearance: AppearanceBackup(
                bearName: AppSettings.string(.bearName),
                themeColor: AppSettings.string(.themeColor),
                bearAccessory: AppSettings.string(.bearAccessory),
                bearScarfColor: AppSettings.string(.bearScarfColor),
                fontStyle: backupFontStyle,
                fontSizeMode: backupListFontSize == "system" ? "system" : "app",
                listFontSize: backupListFontSize,
                character: AppSettings.string(.character),
                characterNames: AppSettings.string(.characterNames),
                characterDisplayMode: AppSettings.string(.characterDisplayMode),
                roomBackgroundMode: AppSettings.string(.roomBackgroundMode),
                appearanceMode: AppSettings.string(.appearanceMode),
                showPhrase: AppSettings.bool(.showPhrase),
                showDoneProgress: AppSettings.bool(.showDoneProgress),
                showProgressBar: AppSettings.bool(.showProgressBar),
                showTodayDecorations: AppSettings.bool(.showTodayDecorations),
                showDonePraise: AppSettings.bool(.showDonePraise),
                listOverdueColor: AppSettings.string(.listOverdueColor),
                seenUnlockIDs: AppSettings.string(.seenUnlockIDs),
                unseenUnlockIDs: AppSettings.string(.unseenUnlockIDs),
                customBackgroundEnabled: AppSettings.bool(.customBackgroundEnabled),
                customBackgroundMode: AppSettings.string(.customBackgroundMode),
                customBackgroundScale: AppSettings.double(.customBackgroundScale),
                customBackgroundOffsetX: AppSettings.double(.customBackgroundOffsetX),
                customBackgroundOffsetY: AppSettings.double(.customBackgroundOffsetY),
                customBackgroundData: CustomBackgroundStore.loadData(),
                alternateIconName: UIApplication.shared.alternateIconName ?? "",
                points: rewardPoints.exportState(),
                widgetDefaults: backupWidgetDefaults,
                widgetPhoto: StoredJSON.loadStringEncoded(SurfacePhotoSettings.self, raw: AppSettings.string(.widgetPhotoSettings))?.normalized ?? SurfacePhotoSettings(),
                widgetPhotoData: SurfacePhotoLocalStore.loadData(.widget),
                liveActivityPhoto: StoredJSON.loadStringEncoded(SurfacePhotoSettings.self, raw: AppSettings.string(.liveActivityPhotoSettings))?.normalized ?? SurfacePhotoSettings(),
                liveActivityPhotoData: SurfacePhotoLocalStore.loadData(.liveActivity)
            ),
            behavior: BehaviorBackup(
                siteSettingsSort: AppSettings.string(.siteSettingsSort),
                watchScope: AppSettings.string(.watchScope),
                watchIncludeOptional: AppSettings.bool(.watchIncludeOptional),
                moveDoneToBottom: AppSettings.bool(.moveDoneToBottom),
                hideDoneToday: AppSettings.bool(.hideDoneToday),
                doneDisplayMode: AppSettings.string(.doneDisplayMode),
                wifiPrefetch: AppSettings.bool(.wifiPrefetch),
                futureRepeatPreviewEnabled: AppSettings.bool(.futureRepeatPreviewEnabled),
                futureRepeatPreviewDays:
                    FutureRepeatPreviewSettings.normalized(
                        AppSettings.int(.futureRepeatPreviewDays)),
                pomodoro: PomodoroStore.loadSettings(),
                health: healthSteps.exportState(),
                weather: weatherTasks.exportState(),
                timeouts: TimeoutSettingsStore.load(),
                dayBoundaryMinutes: taskStore.dayBoundaryMinutes,
                // 過ごし方ごとの通知開始時刻 in its stored
                // form; empty (every kind 「いつも通り」) is
                // written as absent, which restores the same.
                dayKindNotificationStarts: {
                    let raw = AppSettings.string(
                        .dayKindNotificationStarts)
                    return raw.isEmpty ? nil : raw
                }()
            ),
            tasks: taskBackup,
            notifications: NotificationBackup(
                masterEnabled: notificationStore.masterEnabled,
                snoozeMinutes: notificationSettings.snoozeMinutes,
                rules: notificationSettings.rules,
                signingManualExpiry: reminderStore.manualExpiry,
                backupEnabled: reminderStore.backupEnabled,
                backupDays: reminderStore.backupDays,
                backupHour: reminderStore.backupHour,
                backupMinute: reminderStore.backupMinute,
                clearYesterdayDeliveredNotifications:
                    notificationSettings
                        .clearsYesterdayDeliveredNotifications,
                timeSignals: notificationSettings.timeSignals
            ),
            taskAddPermissions: TaskAddPermissionBackup(
                linkAllowed: AppSettings.bool(.linkTaskAddAllowed),
                linkConfirmation: AppSettings.bool(.linkTaskAddConfirmation),
                shortcutAllowed: AppSettings.bool(.shortcutTaskAddAllowed),
                shortcutConfirmation: AppSettings.bool(.shortcutTaskAddConfirmation)
            ),
            appLock: AppLockStore.currentConfig(),
            shareSiteConfirmation: AppSettings.bool(.shareSiteConfirmation),
            backupMain: BackupMainSettings(
                folderName: defaults.string(
                    forKey: "pocketLink.autoBackup.folderName"),
                folderBookmark: defaults.data(
                    forKey: "pocketLink.autoBackup.folderBookmark"),
                generations: BackupSettingsStore.shared.generations,
                weekdays: BackupSettingsStore.shared.weekdays.sorted()),
            // The old single destination is not written any
            // more; the registrations travel as the list
            // below (empty included, so a restore can tell
            // "none" from an older backup). Last sync times
            // and failures stay on this device.
            backupSync: nil,
            backupSyncDestinations:
                BackupSettingsStore.shared.syncDestinations.map {
                    BackupSyncDestinationSettings(
                        name: $0.name,
                        folderName: $0.folderName,
                        folderBookmark: $0.folderBookmark,
                        generations: $0.generations,
                        wifiOnly: $0.wifiOnly,
                        isEnabled: $0.isEnabled)
                },
            backupIncludeCookies: AppSettings.bool(.autoBackupIncludeCookies),
            backupCleanupAfterBackup: AppSettings.bool(.autoBackupCleanupAfterBackup),
            pointsRecordRetentionDays: AppSettings.int(.pointsRecordRetentionDays),
            photoCacheLimitMB: AppSettings.int(.photoCacheLimitMB),
            scheduleFreeTimeMinutes: AppSettings.int(.scheduleFreeTimeMinutes),
            autoLockPreventMinutes: AppSettings.int(.autoLockPreventMinutes),
            defaultTags: DefaultTagsBackup(
                task: DefaultTags.defined(.task),
                site: DefaultTags.defined(.site),
                novel: DefaultTags.defined(.novel)),
            backupSavedPagesFrequency: BackupSettingsStore.shared.savedPagesFrequency,
            backupSavedPagesEveryCount: BackupSettingsStore.shared.savedPagesEveryCount,
            deletedTags: deletedTags,
            diagnosticEnabled:
                AppSettings.bool(.diagnosticEnabled),
            backgroundDiagnosticEnabled:
                AppSettings.bool(.backgroundDiagnosticEnabled),
            backgroundDiagnosticIncludeInBackup:
                AppSettings.bool(
                    .backgroundDiagnosticIncludeInBackup),
            // Lines travel only when overall recording,
            // background recording and inclusion are all
            // on; nil otherwise.
            backgroundDiagnosticLines:
                BackgroundDiagnostic.backupLines
        )

        // Today's record and past expired counts are recomputed
        // exactly like the screen does, even when the app has not
        // been opened today, and written back so the stored
        // records and the backup agree.
        let storedDayRecords = CoreDatabase.loadDayRecords()
        let dayRecords = DayRecordRefresher.refreshed(
            existing: storedDayRecords,
            items: linkStore.items,
            taskCards: taskStore.targetCards(),
            occurrences: taskStore.occurrences,
            badgeTags: BackgroundBadgeTargets.tags(
                on: DayBoundary.logicalDate(for: Date())))
        if dayRecords != storedDayRecords,
           CoreDatabase.databaseExists
            || CoreDatabase.legacyDataExists {
            CoreDatabase.saveDayRecords(dayRecords)
        }
        var dailyNotePhotoData: [String: Data] = [:]
        for (key, record) in dayRecords {
            if let data = DailyNotePhotoStore.loadData(
                fileName: record.dailyPhotoFileName) {
                dailyNotePhotoData[key] = data
            }
        }
        let doneHistory = DoneHistoryStore.load()
        let siteStorage = SavedPageStorageStore.exportAll()
        // Cookies only when the user opted in. An empty array
        // (opted in, but none stored) stays distinct from nil
        // (not included), so restore can tell them apart.
        let cookies: [BackupCookie]? =
            AppSettings.bool(.autoBackupIncludeCookies)
                ? await BackupCookieStore.exportCookies()
                : nil
        return CombinedBackup(
            links: linkStore.items,
            settings: settings,
            dayRecords: dayRecords,
            // Empty collections are written as empty, so a
            // restore can tell "recorded, none" from an
            // older backup that never recorded the field
            // (absent keeps the current state).
            dailyNotePhotoDataByDayKey: dailyNotePhotoData,
            doneHistory: doneHistory,
            // Always written (empty included) so a replace
            // restore can tell "no records" from an older
            // backup that never recorded them.
            pomodoroRecords: PomodoroStore.loadRecords(),
            siteStorage: siteStorage,
            cookies: cookies,
            // Sites inside their deletion-undo window travel
            // with the backup and restore back into the
            // pending list, never the visible one.
            deletionPendingLinks: linkStore.deletionPendingItems)
    }
}

/// Export / import of the in-app browser's cookies
/// (WKWebsiteDataStore.default(), the same store the saved-page
/// browser uses) for backups. Only used when the user opted in
/// with the include-cookies setting.
@MainActor
enum BackupCookieStore {
    static func exportCookies() async -> [BackupCookie] {
        let cookies: [HTTPCookie] = await withCheckedContinuation {
            continuation in
            WKWebsiteDataStore.default().httpCookieStore
                .getAllCookies { continuation.resume(returning: $0) }
        }
        return cookies.map { cookie in
            BackupCookie(
                name: cookie.name,
                value: cookie.value,
                domain: cookie.domain,
                path: cookie.path,
                expiresAt: cookie.expiresDate,
                isSecure: cookie.isSecure,
                isHTTPOnly: cookie.isHTTPOnly,
                sameSite: cookie.properties?[
                    .sameSitePolicy] as? String)
        }
    }

    /// What a cookie restore actually did, in counts
    /// only: cookie names and values are login state and
    /// are never shown. `notRestoredCount` covers every
    /// cookie that could not be put back as written —
    /// already expired, not constructible from its
    /// stored properties, or accepted by `setCookie`
    /// but not held by the store afterwards (which is
    /// how restrictions the backup form cannot express,
    /// such as SameSite or host-only scope, surface).
    /// Cookies kept because 今ある記録を残す already had
    /// them are neither restored nor failed.
    struct ImportResult: Equatable {
        var restoredCount: Int = 0
        var notRestoredCount: Int = 0
        var skippedExistingCount: Int = 0
        /// Restored cookies whose recorded attributes
        /// (HttpOnly, SameSite, Secure) did not come back
        /// as written. Counted per cookie, never by name
        /// or value.
        var attributeDroppedCount: Int = 0

        /// One line for the restore completion message,
        /// or nil when everything that was to be restored
        /// was restored with its attributes.
        var noticeText: String? {
            guard notRestoredCount > 0
                    || attributeDroppedCount > 0 else {
                return nil
            }
            var text = "Cookieは\(restoredCount)件戻し"
            if notRestoredCount > 0 {
                text += "、\(notRestoredCount)件は戻せませんでした"
            }
            if attributeDroppedCount > 0 {
                text += "（うち\(attributeDroppedCount)件は属性が戻りませんでした）"
            }
            return text + "。"
        }
    }

    /// Restores cookies from a backup under the records
    /// choice. Replace (上書き / 置換) deletes every current
    /// cookie first, so an empty backup leaves none; adding
    /// with 今ある記録を残す keeps current cookies and only
    /// adds name/domain/path combinations not present yet.
    /// Whatever can be put back is; the rest is counted
    /// in the result instead of failing the restore.
    /// Note: HTTPCookie created from properties cannot be
    /// marked HttpOnly, so a restored cookie that was
    /// HttpOnly becomes readable from page scripts until
    /// the site sets it again.
    @discardableResult
    static func importCookies(_ cookies: [BackupCookie],
                              replace: Bool) async -> ImportResult {
        let store = WKWebsiteDataStore.default().httpCookieStore
        func allCookies() async -> [HTTPCookie] {
            await withCheckedContinuation { continuation in
                store.getAllCookies {
                    continuation.resume(returning: $0)
                }
            }
        }
        // The store may report a domain with or without
        // its leading dot, so identity ignores that (and
        // case) while the stored domain itself is passed
        // through exactly as written.
        func key(name: String, domain: String,
                 path: String) -> String {
            var host = domain.lowercased()
            if host.hasPrefix(".") { host.removeFirst() }
            return "\(name)\u{1}\(host)\u{1}\(path.isEmpty ? "/" : path)"
        }
        let current = await allCookies()
        if replace {
            for cookie in current {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    store.delete(cookie) { continuation.resume() }
                }
            }
        }
        let existingKeys: Set<String> = replace ? [] : Set(
            current.map {
                key(name: $0.name, domain: $0.domain,
                    path: $0.path)
            })
        // One cookie per name/domain/path: when a backup
        // somehow carries the same one twice, the later
        // entry is the one restored and counted.
        var deduped: [BackupCookie] = []
        var seenKeys: Set<String> = []
        for backup in cookies.reversed() {
            let backupKey = key(
                name: backup.name, domain: backup.domain,
                path: backup.path)
            if seenKeys.insert(backupKey).inserted {
                deduped.append(backup)
            }
        }
        deduped.reverse()

        var result = ImportResult()
        var attempted: [(key: String, backup: BackupCookie)] = []
        for backup in deduped {
            let backupKey = key(
                name: backup.name, domain: backup.domain,
                path: backup.path)
            if existingKeys.contains(backupKey) {
                result.skippedExistingCount += 1
                continue
            }
            if let expiresAt = backup.expiresAt,
               expiresAt <= Date() {
                result.notRestoredCount += 1
                continue
            }
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: backup.name,
                .value: backup.value,
                .domain: backup.domain,
                .path: backup.path.isEmpty ? "/" : backup.path,
            ]
            if let expiresAt = backup.expiresAt {
                properties[.expires] = expiresAt
            }
            if backup.isSecure {
                properties[.secure] = "TRUE"
            }
            if let sameSite = backup.sameSite {
                properties[.sameSitePolicy] = sameSite
            }
            guard let cookie = HTTPCookie(properties: properties)
            else {
                result.notRestoredCount += 1
                continue
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.setCookie(cookie) { continuation.resume() }
            }
            attempted.append((backupKey, backup))
        }
        // `setCookie` reports no error, so what was
        // actually restored is read back from the store:
        // an attempted cookie that is not held afterwards
        // (same name, domain, path and value) counts as
        // not restored, whatever the reason was.
        if !attempted.isEmpty {
            let held = await allCookies()
            let heldByKey = Dictionary(
                held.map {
                    (key(name: $0.name, domain: $0.domain,
                         path: $0.path) + "\u{1}" + $0.value, $0)
                },
                uniquingKeysWith: { first, _ in first })
            for attempt in attempted {
                guard let restored = heldByKey[
                    attempt.key + "\u{1}" + attempt.backup.value]
                else {
                    result.notRestoredCount += 1
                    continue
                }
                result.restoredCount += 1
                let sameSiteDropped =
                    attempt.backup.sameSite != nil
                    && (restored.properties?[
                        .sameSitePolicy] as? String)
                        != attempt.backup.sameSite
                if (attempt.backup.isHTTPOnly
                        && !restored.isHTTPOnly)
                    || (attempt.backup.isSecure
                        && !restored.isSecure)
                    || sameSiteDropped {
                    result.attributeDroppedCount += 1
                }
            }
        }
        return result
    }
}

extension View {
    /// A settings action row label: left-aligned like the
    /// other settings rows, with the whole row width as
    /// the tap area. A plain Label button in a Form is
    /// centered and only its icon and text take taps, so
    /// the empty sides of the row look tappable but do
    /// nothing. No background or extra padding: once the
    /// section itself renders as a normal Form section,
    /// the row already has the same spacing and separators
    /// as the other settings rows, and adding a button
    /// background would double that up.
    func settingsActionRowLabel() -> some View {
        modifier(SettingsActionRowLabelModifier())
    }
}

private struct SettingsActionRowLabelModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// Backup settings section for the data settings tab.
struct BackupSettingsSection: View {
    /// Opens the file picker for a backup restore.
    /// Restore keeps its own entrance, unchanged.
    var onRestoreFile: () -> Void = {}
    /// Opens the file picker for a generic import
    /// file (tasks / templates / sites), which goes
    /// to the add-only import preview.
    var onImportFile: () -> Void = {}
    /// Called when leaving the cleanup screen (which deletes
    /// unused frozen versions directly in the database) and
    /// when a backup run from this screen finishes (it works
    /// on fresh stores and may run automatic cleanup), so
    /// the caller can reload its live stores before they
    /// save anything back over those changes.
    var onCleanupFinished: @MainActor () -> Void = {}
    @ObservedObject private var store = BackupSettingsStore.shared
    /// One folder picker per button row, hanging
    /// off the row that opens it. A single picker
    /// on the first row never presented when the
    /// sync-destination row was tapped after
    /// scrolling, because its host row was off
    /// screen. The name entry after choosing a
    /// sync folder is a push, not a sheet, so the
    /// two pickers no longer compete with a sheet
    /// presentation. Neither picker hangs off the
    /// section: a presentation modifier on a Form
    /// section makes SwiftUI treat the whole
    /// section as one row, which put the header
    /// inside the card, dropped the separators and
    /// centered the buttons.
    @State private var showingBackupFolderPicker = false
    @State private var showingSyncFolderPicker = false
    @State private var pendingSyncFolder: PendingSyncFolder?
    @State private var syncEditMode: EditMode = .inactive
    /// Orphan-cleanup count / size for the row below,
    /// held outside the screen with its recalculation
    /// flag (see CleanupSummaryCenter). The scan used
    /// to run where the row is drawn, which froze
    /// scrolling in 設定→データ at this row; now the
    /// row only reads the held result and shows
    /// 「確認中」 while a calculation runs.
    @ObservedObject private var cleanupSummaryCenter =
        CleanupSummaryCenter.shared
    @AppStorage(AppSettings.key(.pointsRecordRetentionDays))
    private var pointsRecordRetentionDays =
        AppSettings.defaultInt(.pointsRecordRetentionDays)

    private var cleanupSummaryText: String {
        guard !cleanupSummaryCenter.isCalculating,
              let summary = cleanupSummaryCenter.summary
        else { return "確認中" }
        let size = ByteCountFormatter.string(
            fromByteCount: summary.totalBytes,
            countStyle: .file)
        return "\(summary.count)件・\(size)"
    }

    var body: some View {
        Section("バックアップ") {
            Button {
                showingBackupFolderPicker = true
            } label: {
                HStack {
                    Label("保存先フォルダ", systemImage: "folder")
                    Spacer()
                    Text(store.folderName ?? "未設定")
                        .foregroundStyle(.secondary)
                }
                .settingsActionRowLabel()
            }
            .fileImporter(
                isPresented: $showingBackupFolderPicker,
                allowedContentTypes: [.folder]
            ) { result in
                guard case .success(let url) = result
                else { return }
                store.setFolder(url)
            }
            Picker("世代数", selection: $store.generations) {
                ForEach(
                    BackupSettingsStore.generationChoices,
                    id: \.self
                ) { count in
                    Text("\(count)世代").tag(count)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("実行曜日")
                WeekdayToggleRowView(
                    tag: "バックアップ",
                    weekdays: store.weekdays,
                    tint: .accentColor,
                    onToggle: { store.toggleWeekday($0) })
                if store.weekdays.isEmpty {
                    Text("曜日が選ばれていないため、ショートカットでは実行されません。")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            Picker(
                AppSettings.label(.autoBackupSavedPagesFrequency),
                selection: $store.savedPagesFrequency
            ) {
                ForEach(
                    AppSettings.choices(
                        .autoBackupSavedPagesFrequency),
                    id: \.value
                ) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            if store.savedPagesFrequency == "everyCount" {
                HStack {
                    Text("何回に1回含めるか")
                    Spacer()
                    TextField(
                        "回数",
                        value: $store.savedPagesEveryCount,
                        format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                    Text("回")
                        .foregroundStyle(.secondary)
                    Stepper(
                        "", value: $store.savedPagesEveryCount,
                        in: 2...99)
                        .labelsHidden()
                }
            }
            Button {
                Task { await store.run(respectWeekday: false) }
            } label: {
                Group {
                    if store.isRunning {
                        Label("バックアップ中", systemImage: "hourglass")
                    } else {
                        Label("今すぐバックアップ", systemImage: "externaldrive.badge.plus")
                    }
                }
                .settingsActionRowLabel()
            }
            .disabled(store.isRunning || !store.isConfigured)
            Button {
                Task {
                    await store.run(
                        respectWeekday: false,
                        forceIncludeSavedPages: true)
                }
            } label: {
                Label(
                    "保存ページも含めてバックアップ",
                    systemImage: "archivebox")
                    .settingsActionRowLabel()
            }
            .disabled(store.isRunning || !store.isConfigured)
            SettingsExplanationView("バックアップの中身：ZIPで、保存ページは頻度設定に従います。「保存ページも含めてバックアップ」では頻度に関係なく、その時点の保存ページを全部含め、ファイル名の末尾が「-full」になります。新しいウィジェットの初期値は含みますが、長押しで個別に変えたウィジェット設定は、設定の初期化とバックアップの対象外です。")
            Button { onRestoreFile() } label: {
                Label("リストア", systemImage: "arrow.counterclockwise")
                    .settingsActionRowLabel()
            }
            SettingsExplanationView("リストア：このアプリのバックアップファイルを選んで戻します。内容と件数を確認してからでないと変わりません。")
            Button { onImportFile() } label: {
                Label("ファイルを取り込む", systemImage: "square.and.arrow.down")
                    .settingsActionRowLabel()
            }
            SettingsExplanationView("ファイルを取り込む：取り込みファイル（タスク・テンプレート・サイト）を選んで追加します。内容と件数を確認してからでないと変わりません。取り込みは追加だけで、今あるタスク・サイトは消えたり置き換わったりしません。")
            Toggle("Cookieを含める", isOn: $store.includeCookies)
            if store.includeCookies {
                Text("サイトにログインした状態（Cookie）がバックアップファイルに入ります。ファイルが漏れると、ログインを乗っ取られる危険があります。")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if let lastSuccessAt = store.lastSuccessAt {
                Text("最後のバックアップ \(lastSuccessAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let lastError = store.lastError {
                Text("失敗: \(lastError)")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            SettingsExplanationView("裏バックアップの曜日：選んだ曜日だけ実行します。「今すぐバックアップ」は曜日を無視します。古いバックアップは世代数まで減らしますが、このアプリが作ったファイルだけが対象です。")
            DisclosureGroup("同期コピー先") {
                if store.syncDestinations.isEmpty {
                    Text("未設定")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.syncDestinations) { destination in
                    HStack(spacing: 10) {
                        Toggle(
                            "同期コピー先「\(destination.name)」",
                            isOn: Binding(
                                get: { destination.isEnabled },
                                set: { enabled in
                                    store.updateSyncDestination(
                                        id: destination.id
                                    ) { $0.isEnabled = enabled }
                                }))
                            .labelsHidden()
                        NavigationLink {
                            SyncDestinationDetailView(
                                destinationID: destination.id,
                                initialName: destination.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(destination.name)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(destination.folderName)
                                        .lineLimit(1)
                                    if let error =
                                        destination.lastSyncError {
                                        Text("失敗: \(error)")
                                            .foregroundStyle(.red)
                                            .lineLimit(1)
                                    } else if let lastSyncAt =
                                        destination.lastSyncAt {
                                        Text("最後の同期コピー \(lastSyncAt.formatted(date: .abbreviated, time: .shortened))")
                                            .lineLimit(1)
                                    }
                                }
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onMove { offsets, destination in
                    store.moveSyncDestinations(
                        fromOffsets: offsets,
                        toOffset: destination)
                }
                HStack {
                    Button {
                        showingSyncFolderPicker = true
                    } label: {
                        Label(
                            "同期コピー先を追加",
                            systemImage: "plus")
                    }
                    .fileImporter(
                        isPresented:
                            $showingSyncFolderPicker,
                        allowedContentTypes: [.folder]
                    ) { result in
                        guard case .success(let url) =
                                result
                        else { return }
                        pendingSyncFolder =
                            PendingSyncFolder(url: url)
                    }
                    // The name entry is pushed, not
                    // sheeted: a sheet presented right
                    // after the folder picker dismissed
                    // the settings sheet itself back
                    // to the list.
                    .navigationDestination(
                        item: $pendingSyncFolder
                    ) { pending in
                        SyncDestinationAddView(
                            folderURL: pending.url)
                    }
                    Spacer()
                    if store.syncDestinations.count > 1 {
                        Button(
                            syncEditMode == .active
                                ? "完了" : "並び替え") {
                            withAnimation {
                                syncEditMode =
                                    syncEditMode == .active
                                    ? .inactive : .active
                            }
                        }
                    }
                }
                SettingsExplanationView("同期コピー：バックアップ後、上から順に合わせます。オフのコピー先と、「Wi-Fi時のみ」がオンでWi-Fiでないコピー先は飛ばし、次回のバックアップで合わせます。このアプリが作ったファイルだけが対象です。")
            }
            .environment(\.editMode, $syncEditMode)
            NavigationLink {
                CleanupView()
                    .onDisappear {
                        onCleanupFinished()
                        // Back on the data tab: calculate
                        // if a deletion on the cleanup
                        // screen set the flag.
                        cleanupSummaryCenter.dataTabAppeared()
                    }
            } label: {
                HStack {
                    Label("お掃除確認", systemImage: "trash")
                    Spacer()
                    Text(cleanupSummaryText)
                        .foregroundStyle(.secondary)
                }
            }
            .onAppear {
                // Scrolling the row in only checks the
                // recalculation flag; it does not
                // recalculate by itself.
                cleanupSummaryCenter.dataTabAppeared()
            }
            .onChange(of: store.isRunning) { _, isRunning in
                // A backup just finished on this screen.
                // The count is recalculated only if its
                // automatic cleanup actually deleted
                // something and set the flag. The backup
                // ran on fresh stores, so it may also
                // have generated occurrences or cleaned
                // up in the database behind the live
                // stores: let the caller reload them
                // either way.
                if !isRunning {
                    cleanupSummaryCenter.startIfNeeded()
                    onCleanupFinished()
                }
            }
            Toggle("バックアップ後に自動お掃除",
                   isOn: $store.cleanupAfterBackup)
            Picker(
                AppSettings.label(.pointsRecordRetentionDays),
                selection: $pointsRecordRetentionDays
            ) {
                ForEach(
                    AppSettings.choices(
                        .pointsRecordRetentionDays),
                    id: \.value
                ) { choice in
                    Text(choice.label)
                        .tag(Int(choice.value) ?? 7)
                }
            }
            SettingsExplanationView("ポイント記録の保持：精算済みだけ、期限を過ぎたら消します。精算した日からこの日数を過ぎた分を、日替わり処理で消します。未精算のウィジェット／Watch操作は消しません。お掃除確認からまとめて消すこともできます。")
        }
    }
}

/// A folder just chosen for a new sync-copy destination,
/// waiting for its name.
private struct PendingSyncFolder: Identifiable, Hashable {
    let id = UUID()
    let url: URL
}

/// Naming a new sync-copy destination. The name is the
/// user's own label for the destination, separate from
/// the folder name, so the field starts empty and the
/// folder name is never filled in as the name. The name
/// is required, and a name another destination uses
/// cannot be saved.
private struct SyncDestinationAddView: View {
    let folderURL: URL
    @ObservedObject private var store = BackupSettingsStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var saveError: String?

    var body: some View {
        Form {
            Section {
                HStack {
                    Label("フォルダ", systemImage: "folder")
                    Spacer()
                    Text(folderURL.lastPathComponent)
                        .foregroundStyle(.secondary)
                }
                TextField("名前", text: $name)
                if let error = store
                    .syncDestinationNameError(name) {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if let saveError {
                    Text(saveError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("同期コピー先を追加")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("キャンセル") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("追加") {
                    if let error = store.addSyncDestination(
                        name: name, folder: folderURL) {
                        saveError = error
                    } else {
                        dismiss()
                    }
                }
                .disabled(
                    store.syncDestinationNameError(name)
                        != nil)
            }
        }
    }
}

/// One sync-copy destination: name, folder, generations,
/// Wi-Fi only and deletion. Deleting asks first, because
/// the registration (including its settings) goes away;
/// files in the folder are never touched.
private struct SyncDestinationDetailView: View {
    let destinationID: UUID
    @ObservedObject private var store = BackupSettingsStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var showingFolderPicker = false
    @State private var showingDeleteConfirm = false
    @State private var saveError: String?

    init(destinationID: UUID, initialName: String) {
        self.destinationID = destinationID
        _name = State(initialValue: initialName)
    }

    private var destination: BackupSyncDestination? {
        store.syncDestinations.first { $0.id == destinationID }
    }

    var body: some View {
        Form {
            if let destination {
                Section {
                    TextField("名前", text: $name)
                    if let error = store
                        .syncDestinationNameError(
                            name, excluding: destinationID) {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    Button("名前を保存") {
                        saveError = store.renameSyncDestination(
                            id: destinationID, name: name)
                    }
                    .disabled(
                        store.syncDestinationNameError(
                            name, excluding: destinationID)
                            != nil
                            || name.trimmingCharacters(
                                in: .whitespacesAndNewlines)
                                == destination.name)
                    Button {
                        showingFolderPicker = true
                    } label: {
                        HStack {
                            Label(
                                "同期コピー先フォルダ",
                                systemImage: "folder")
                            Spacer()
                            Text(destination.folderName)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Picker(
                        "同期コピーの世代数",
                        selection: Binding(
                            get: { destination.generations },
                            set: { generations in
                                store.updateSyncDestination(
                                    id: destinationID
                                ) { $0.generations = generations }
                            })) {
                        Text("本体と同じ").tag(0)
                        ForEach(
                            BackupSettingsStore
                                .generationChoices,
                            id: \.self
                        ) { count in
                            Text("\(count)世代").tag(count)
                        }
                    }
                    Toggle(
                        "Wi-Fi時のみ同期コピー",
                        isOn: Binding(
                            get: { destination.wifiOnly },
                            set: { wifiOnly in
                                store.updateSyncDestination(
                                    id: destinationID
                                ) { $0.wifiOnly = wifiOnly }
                            }))
                    if let lastSyncAt = destination.lastSyncAt {
                        Text("最後の同期コピー \(lastSyncAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let lastSyncError =
                        destination.lastSyncError {
                        Text("同期コピー失敗: \(lastSyncError)")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    if let saveError {
                        Text(saveError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    Button(
                        role: .destructive
                    ) {
                        showingDeleteConfirm = true
                    } label: {
                        Label(
                            "この同期コピー先を削除",
                            systemImage: "trash")
                    }
                }
            } else {
                Text("この同期コピー先は削除されています。")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(destination?.name ?? "同期コピー先")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showingFolderPicker,
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let url) = result {
                saveError = store.setSyncDestinationFolder(
                    id: destinationID, folder: url)
            }
        }
        .confirmationDialog(
            "同期コピー先「\(destination?.name ?? "")」を削除しますか",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("削除", role: .destructive) {
                store.removeSyncDestination(id: destinationID)
                dismiss()
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("登録だけを消します。フォルダの中のファイルは消えません。")
        }
    }
}

// MARK: - Background Shortcut guide (settings)

/// How to set up the background Shortcut actions in the Shortcuts
/// app. Shown in settings → データ, tap to open; the same text is
/// in the README manual.
struct BackgroundShortcutGuideSection: View {
    @State private var isExpanded = false

    var body: some View {
        Section {
            DisclosureGroup("裏で動くショートカットの作り方",
                            isExpanded: $isExpanded) {
                SettingsExplanationView("裏ショートカット：オートメーションで時刻を指定して実行します。「すぐに実行」にし、実行通知をオフにすると静かです。複数を続けて実行するときは、日替わり処理→サイト全更新→ホーム画面更新→バックアップの順にしてください。サイト全更新で最新を取ってから、ホーム画面更新で表示を合わせるためです。")
                guideRow(
                    "日替わり処理（裏）",
                    "アプリの日の区切り時刻の少しあとに実行します。ウィジェット／Watchで押した操作の反映、期限切れの終了、昨日の記録、今日のタスク作成、天気の確認、通知予約の作り直しをします。通知設定で「日替わり処理で昨日分の通知を消す」がオンのときは、昨日までの未完了通知・リマインダー・ポモドーロ終了通知も消します。")
                guideRow(
                    "サイトを全更新する（裏）",
                    "サイトを最新確認します。通信を使うため、Wi-Fiのときだけ実行するのがおすすめです。終わった分だけ保存されるので、何回か呼ぶと続きから進みます。")
                guideRow(
                    "ホーム画面を更新する（裏）",
                    "バッジ、ウィジェット、通知、Live Activity、Apple Watchを最新の状態にします。サイト全更新のあとに続けて実行すると、朝の表示がそろいます。")
                guideRow(
                    "バックアップする（裏）",
                    "設定→データのバックアップで、保存先フォルダを先に選んでください。選んだ曜日だけ実行されます。")
                guideRow(
                    "ポモドーロを開始する（裏）／終了する（裏）",
                    "アプリを開かずにポモドーロを開始・終了します。集中時間はアプリの設定に従います。")
                Text("どのアクションも、アプリを開かずに裏で動きます。ポイントの精算とヘルスケア歩数の判定は、アプリを開いたときに行います。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func guideRow(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Day rollover (日替わり処理（裏）)

/// The day-rollover order agreed with the user: apply pending
/// widget / Watch actions, expire overdue tasks (stopping the
/// Pomodoro timer), save yesterday's record, create today's
/// recurring tasks, check the weather task, clear yesterday's
/// delivered notifications when that setting is on, then rebuild
/// notification reservations (reminder conditions included).
/// Points and health steps stay foreground-only; the
/// share-sheet inbox is imported here too. Badge, widget,
/// Watch and Live Activity updates stay with the home screen
/// update.
@MainActor
enum BackgroundDayRollover {
    static func run() async {
        let diagnostic = BackgroundDiagnosticRun(
            entrance: "日替わり処理")
        if StartupGuard.blocksDerivedRebuild {
            // Day rollover has no entrance guard of its own
            // (existing behaviour); record the state so a
            // later reader can tell data may have been empty.
            diagnostic.stage(
                "判定", result: "見送り",
                reason: "保存データを読めない状態で継続")
        } else {
            diagnostic.stage("判定")
        }
        let linkStore = LinkStore()
        let taskStore = TaskStore(generateOnInit: false)
        // 1. Reflect widget / Watch taps first, so a task done
        //    there is not treated as expired below. With Face ID
        //    lock on this stays queued until unlock, as in the
        //    foreground.
        PendingActionApplier.applyInBackground(
            linkStore: linkStore, taskStore: taskStore,
            diagnostic: diagnostic)
        // 2. Expire overdue tasks; a started one that expired
        //    stops the Pomodoro timer right away.
        let expiredStarted = taskStore.expireOverdueTasks()
        if expiredStarted {
            PomodoroStore.perform(action: "end")
        }
        diagnostic.stage(
            "期限切れ終了",
            counts: "開始中終了=\(expiredStarted ? 1 : 0)")
        // 3. Finalise yesterday's record before today's tasks are
        //    created.
        BackgroundDayRecordSaver.saveYesterday(linkStore: linkStore,
                                               taskStore: taskStore)
        diagnostic.stage("昨日の記録")
        // Settled point records past the retention setting.
        RewardPointsStore().pruneSettledAwards()
        diagnostic.stage("ポイント整理")
        // 4. Create today's recurring tasks.
        taskStore.generateOccurrencesEndingPomodoroIfNeeded()
        diagnostic.stage("繰り返し生成")
        // 5. Weather task check (once per day). A failed location
        //    or forecast fetch does not mark the day checked, so
        //    opening the app retries it.
        let weather = WeatherTaskStore()
        await weather.check(
            boundary: DayBoundary(minutes: taskStore.dayBoundaryMinutes),
            fromBackgroundShortcut: true,
            diagnostic: diagnostic
        ) { kind, logicalDay, memo, title in
            WeatherTaskCreator.create(
                kind: kind, logicalDay: logicalDay, memo: memo,
                title: title, linkStore: linkStore,
                taskStore: taskStore, weather: weather)
        }
        // 6. When the setting is on, remove delivered
        //    notifications from before the current logical day.
        //    Today's delivered notifications stay, so chains
        //    already notified today are not notified again.
        await DeliveredNotificationCleaner
            .clearYesterdayDeliveredNotifications(
                boundary: DayBoundary(
                    minutes: taskStore.dayBoundaryMinutes))
        diagnostic.stage("配信済み通知削除")
        // 7. Rebuild notification reservations for the new day,
        // judging reminder conditions on the state just made.
        await BackgroundNotificationUpdater.rebuild(
            linkStore: linkStore, taskStore: taskStore,
            diagnostic: diagnostic)
        diagnostic.finish()
    }
}
