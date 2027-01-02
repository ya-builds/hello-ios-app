import CryptoKit
import Foundation

/// Priority inside the one serial novel text
/// extraction queue. The episode being displayed
/// and a manual 「テキスト抽出」 go first; every
/// fetched episode still extracts, one at a time,
/// without holding a site/domain slot.
enum NovelExtractionPriority: Int, Codable, Comparable {
    case high = 0
    case normal = 1

    static func < (
        lhs: NovelExtractionPriority,
        rhs: NovelExtractionPriority
    ) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// The extraction settings actually used for one
/// attempt, kept with a failure so display does
/// not retry while they are unchanged. Wording
/// identity is deliberately not part of it:
/// re-registering the same text and match kind is
/// not a settings change.
struct NovelExtractionSettingsSignature:
    Codable, Equatable {
    struct Wording: Codable, Equatable {
        var text: String
        var matchKind: String
    }

    var enabled: Bool
    var registeredDomain: String?
    var chapterTitleWording: [Wording]
    var chapterHeadingWording: [Wording]
    var bodyStartWording: [Wording]
    var bodyEndWording: [Wording]
    var keepsFurigana: Bool
    var keepsBodyImages: Bool
    var discardsPageDataAfterExtraction: Bool

    init(
        enabled: Bool,
        registeredDomain: String?,
        settings: NovelDomainSettings
    ) {
        self.enabled = enabled
        self.registeredDomain = registeredDomain
        func wordings(
            _ values: [NovelWording]
        ) -> [Wording] {
            values.map {
                Wording(
                    text: $0.trimmedText,
                    matchKind: $0.matchKind.rawValue)
            }
        }
        chapterTitleWording = wordings(
            settings.effectiveChapterTitleWording)
        chapterHeadingWording = wordings(
            settings.effectiveChapterHeadingWording)
        bodyStartWording = wordings(
            settings.effectiveBodyStartWording)
        bodyEndWording = wordings(
            settings.effectiveBodyEndWording)
        keepsFurigana = settings.keepsFurigana
        keepsBodyImages = settings.keepsBodyImages
        discardsPageDataAfterExtraction =
            settings.discardsPageDataAfterExtraction
    }

    @MainActor
    static func current(
        pageURL: URL
    ) -> NovelExtractionSettingsSignature {
        let store = NovelStore.shared
        return NovelExtractionSettingsSignature(
            enabled: store.settings.enabled,
            registeredDomain: store.registeredDomain(
                forHost: pageURL.host),
            settings: store.domainSettings(
                forHost: pageURL.host))
    }
}

/// One extraction failure, with the settings that
/// produced it. It is page data, not a setting:
/// a settings reset does not delete it, but the
/// reset settings differ from the recorded ones,
/// so display may retry after a reset.
struct NovelExtractionFailureRecord:
    Codable, Equatable, Identifiable {
    var id: UUID
    var siteID: UUID
    var siteTitle: String?
    var registeredURLString: String?
    var pageURLString: String
    var normalizedURL: String
    var signature: NovelExtractionSettingsSignature
    var failedAt: Date

    var pageURL: URL? { URL(string: pageURLString) }
}

/// One fetched page waiting for extraction, or
/// one fetched update-check page waiting for its
/// changed-or-not judgement and extraction. Only
/// pages actually fetched enter this queue; saved
/// unextracted pages are never scanned into it.
struct NovelExtractionJob:
    Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        case savedPage
        case updateCheck
    }

    var id: UUID
    var kind: Kind
    var priority: NovelExtractionPriority
    var sequence: Int64
    var createdAt: Date
    var siteID: UUID
    var siteTitle: String?
    var registeredURLString: String?
    var pageURLString: String
    var normalizedURL: String
    /// Registration as the contents parser must see
    /// it for a contents page fetched before it is
    /// registered as one. Nil for ordinary jobs,
    /// which read the current registration.
    var itemOverride: LinkItem?
    /// Identity of the archive this job was queued
    /// for. A newer save coalesces into a waiting
    /// job or queues a follow-up behind a running
    /// one; an older result never replaces newer
    /// page data.
    var archiveFingerprint:
        PageArchiveStore.ContentFingerprint?
    var forceRetry: Bool
    /// Clear generation captured when the
    /// operation that queued this job began (the
    /// fetch, the display, the manual extraction),
    /// carried in the persisted job so a removal
    /// while the job waits or runs discards its
    /// result instead of putting text back onto a
    /// cleared page. Nil only in jobs persisted
    /// before the generation was carried; those
    /// keep the existing identity checks alone.
    var clearGeneration: Int?

    // Unified update-check context. The fetched
    // archive itself is staged in a file beside
    // the queue (see NovelExtractionQueueStore),
    // because judging it may save it or may save
    // nothing; it must not overwrite the held page
    // before the judgement.
    var stagedArchiveFileName: String?
    var targetURLString: String?
    var etag: String?
    var lastModified: String?
    var heldHasArchive: Bool?
    var heldHasNovelText: Bool?
    var heldHTMLFingerprint:
        PageArchiveStore.ContentFingerprint?
    var heldNovelTextFingerprint:
        PageArchiveStore.ContentFingerprint?
    var heldPreviousURLString: String?
    var heldNextURLString: String?
    var linksPreviousURLString: String?
    var linksNextURLString: String?
    var readingURLString: String?
    var updateGeneration: Int?

    var pageURL: URL? { URL(string: pageURLString) }
    var registeredURL: URL? {
        registeredURLString.flatMap(URL.init(string:))
    }
    /// The carried clear generation as a token,
    /// when the job carries one.
    var saveToken: PageArchiveStore.SaveToken? {
        clearGeneration.map {
            PageArchiveStore.saveToken(
                capturedGeneration: $0)
        }
    }
}

enum NovelExtractionOutcome: Equatable {
    case extracted
    case contentsRecorded
    case failed
    case login
    case notApplicable
    case noArchive
    case superseded
    case updateFresh
    case updateCache
    case updateFailed

    var succeeded: Bool {
        switch self {
        case .extracted, .contentsRecorded,
             .updateFresh, .updateCache:
            return true
        case .failed, .login, .notApplicable,
             .noArchive, .superseded, .updateFailed:
            return false
        }
    }
}

struct NovelExtractionResult: Equatable {
    var outcome: NovelExtractionOutcome
    var queueWaitSeconds: TimeInterval = 0
    var extractionSeconds: TimeInterval = 0
    var signature: NovelExtractionSettingsSignature?
    var updateOutcome:
        NovelStore.NovelUpdateCheckOutcome?
}

/// Persistent store for the extraction queue and
/// failure records: one small file per job and
/// per failure in the app group container,
/// travelling in ZIP backups in the catalogue.
/// The staged
/// archive of an update-check job is a file under
/// Application Support; it is not in backups (a
/// restored update job without its staged body
/// cannot judge the fetched page and is dropped
/// on restore, so the next update fetches again).
enum NovelExtractionQueueStore {
    /// Posted after jobs are removed or replaced
    /// outside the queue's own finish path
    /// (deletion, cleanup, restore), so anyone
    /// waiting on a vanished job is answered at
    /// once instead of at the next job's finish.
    static let jobsChangedNotification =
        Notification.Name(
            "pocketLink.novelExtractionJobsChanged")
    /// The pre-per-job-file store: one JSON
    /// document holding every job and failure.
    /// Read once to migrate (see
    /// `migrateIfNeededLocked`) and then left
    /// untouched, so nothing already queued is
    /// lost if the migration is interrupted and
    /// an older version still sees the queue as
    /// it was when it last ran.
    private static let legacyKey =
        "pocketLink.novelExtractionQueue.v1"
    private static let lock = NSLock()

    private static func notifyJobsChanged() {
        NotificationCenter.default.post(
            name: jobsChangedNotification,
            object: nil)
    }

    /// The legacy whole-queue document, kept
    /// only to decode it during migration.
    struct State: Codable {
        var jobs: [NovelExtractionJob] = []
        var failures: [NovelExtractionFailureRecord] = []
        var nextSequence: Int64 = 1
        var claimOwner: String?
        var claimJobID: UUID?
        var claimExpiresAt: Date?
    }

    /// The small shared record beside the
    /// per-job files: the next sequence number
    /// and the serial claim. Shared with the
    /// background process the same way the
    /// domain gate is, so a claim taken by a
    /// night run is visible in the foreground
    /// and the queue stays serial across
    /// processes. `queueRevision` counts queue
    /// changes (a job or failure record added,
    /// replaced or removed; claiming and
    /// renewing do not count), so a process
    /// holding the waiting list in memory can
    /// tell from this one small record whether
    /// another process changed the queue and
    /// the list must be read again. It is
    /// optional so records written before it
    /// existed still decode (as revision 0),
    /// and older code reading a record that
    /// carries it simply ignores the field.
    private struct Meta: Codable {
        var nextSequence: Int64 = 1
        var claimOwner: String?
        var claimJobID: UUID?
        var claimExpiresAt: Date?
        var queueRevision: Int64?
    }

    /// Extraction jobs still in the store —
    /// waiting plus the one running, the same
    /// count `jobs().count` gave, except that
    /// a job whose file replacement was
    /// interrupted and so has two files counts
    /// once. `maximum` is the largest current
    /// count seen since this process first
    /// read the queue or since
    /// `resetMaximumPendingJobCount()`,
    /// whichever is later, so a measurement
    /// can reset at its start and read the
    /// peak and the closing count at its end.
    struct PendingCounts: Equatable {
        var current: Int
        var maximum: Int
    }

    /// One file per job and per failure record
    /// under the app group container (the same
    /// sharing the legacy defaults used). The
    /// waiting list itself is held in memory
    /// (see `Index`): queueing, claiming,
    /// finishing or looking up one job touches
    /// that job's file, the meta record and
    /// the in-memory list — never an
    /// enumeration, parse or sort of every
    /// file name, and never a decode or encode
    /// of every waiting job. However long the
    /// queue grows, one job's handling stays
    /// one job's size. The file name carries
    /// the sort and lookup fields (priority,
    /// sequence, kind, site, page hash, job
    /// ID), which is what the in-memory list
    /// is built from when it is (re)read.
    private static var directory: URL? {
        let base = PhoneWidgetAppGroup.containerURL
            ?? FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask).first
        return base?.appendingPathComponent(
            "NovelExtractionQueueJobs",
            isDirectory: true)
    }

    private static var legacyDefaults: UserDefaults {
        PhoneWidgetAppGroup.defaults ?? .standard
    }

    private static func urlHash(
        _ normalizedURL: String
    ) -> String {
        SHA256.hash(
            data: Data(normalizedURL.utf8)
        ).map { String(format: "%02x", $0) }
            .joined()
    }

    private static func jobFileName(
        _ job: NovelExtractionJob
    ) -> String {
        let sequence = String(format: "%012lld",
                              job.sequence)
        return "job_\(job.priority.rawValue)"
            + "_\(sequence)_\(job.kind.rawValue)"
            + "_\(job.siteID.uuidString)"
            + "_\(urlHash(job.normalizedURL))"
            + "_\(job.id.uuidString).json"
    }

    private static func failureFileName(
        siteID: UUID, normalizedURL: String
    ) -> String {
        "failure_\(siteID.uuidString)"
            + "_\(urlHash(normalizedURL)).json"
    }

    private struct JobFile {
        var name: String
        var priority: Int
        var sequence: Int64
        var kind: String
        var siteID: String
        var urlHash: String
        var jobID: String

        var pageKey: String {
            kind + "|" + siteID + "|" + urlHash
        }

        /// Claim order: priority, then sequence,
        /// then job ID between equal sequences
        /// (two processes can allocate the same
        /// sequence in a race; the order between
        /// those two is then fixed, and no job
        /// is lost). The file name breaks the
        /// last tie — the two files of one job
        /// whose replacement was interrupted —
        /// so every entry has one place in the
        /// list; between distinct jobs it never
        /// decides anything.
        static func isOrderedBefore(
            _ lhs: JobFile, _ rhs: JobFile
        ) -> Bool {
            if lhs.priority != rhs.priority {
                return lhs.priority < rhs.priority
            }
            if lhs.sequence != rhs.sequence {
                return lhs.sequence < rhs.sequence
            }
            if lhs.jobID != rhs.jobID {
                return lhs.jobID < rhs.jobID
            }
            return lhs.name < rhs.name
        }
    }

    private static func pageKey(
        kind: String, siteID: String, urlHash: String
    ) -> String {
        kind + "|" + siteID + "|" + urlHash
    }

    private static func parseJobFileName(
        _ name: String
    ) -> JobFile? {
        guard name.hasPrefix("job_"),
              name.hasSuffix(".json") else { return nil }
        let parts = name.dropLast(5)
            .split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count == 7,
              let priority = Int(parts[1]),
              let sequence = Int64(parts[2])
        else { return nil }
        return JobFile(
            name: name, priority: priority,
            sequence: sequence,
            kind: String(parts[3]),
            siteID: String(parts[4]),
            urlHash: String(parts[5]),
            jobID: String(parts[6]))
    }

    /// The site a failure file belongs to, from
    /// its name, or nil when the name is not a
    /// failure file this store wrote.
    private static func failureSiteID(
        inName name: String
    ) -> String? {
        guard name.hasPrefix("failure_"),
              name.hasSuffix(".json") else { return nil }
        let parts = name.dropLast(5)
            .split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        return String(parts[1])
    }

    private static func ensureDirectoryLocked() -> URL? {
        guard let directory else { return nil }
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true)
        return directory
    }

    private static func listNamesLocked() -> [String] {
        guard let directory = ensureDirectoryLocked()
        else { return [] }
        return (try? FileManager.default
            .contentsOfDirectory(atPath: directory.path))
            ?? []
    }

    /// The waiting list in memory: every job
    /// file's parsed name in claim order, with
    /// lookups by job, by page and by site,
    /// and the failure files' names by site.
    /// Job contents are never held here; one
    /// job's handling reads that job's file.
    /// Built once when this process first
    /// touches the queue and rebuilt only when
    /// the meta record's queue revision says
    /// another process changed the queue, when
    /// a whole-queue read (backup) asks for
    /// the files as they stand, or when a
    /// claim finds nothing to claim (the
    /// safety re-read in `claimNext`). This
    /// process's own additions, replacements
    /// and removals update it entry by entry.
    /// Every access is under `lock`.
    private struct Index {
        var entriesByName: [String: JobFile] = [:]
        var sortedNames: [String] = []
        var namesByJobID: [String: [String]] = [:]
        /// Names for one page and kind, in claim
        /// order, so coalescing and page lookup
        /// take the same first job the sorted
        /// file list gave.
        var namesByPage: [String: [String]] = [:]
        var namesBySite: [String: [String]] = [:]
        var failureNames: Set<String> = []
        var failureNamesBySite: [String: Set<String>] = [:]
        /// The meta queue revision this list
        /// reflects.
        var revision: Int64 = 0

        var currentCount: Int { namesByJobID.count }

        init(
            entries: [JobFile],
            failureNames: [String],
            revision: Int64
        ) {
            self.revision = revision
            // `entries` arrive in claim order, so
            // each page's list is built in claim
            // order by appending.
            for entry in entries {
                entriesByName[entry.name] = entry
                sortedNames.append(entry.name)
                namesByJobID[entry.jobID, default: []]
                    .append(entry.name)
                namesByPage[entry.pageKey, default: []]
                    .append(entry.name)
                namesBySite[entry.siteID, default: []]
                    .append(entry.name)
            }
            for name in failureNames {
                insertFailure(name: name)
            }
        }

        /// Where `entry` belongs in claim order.
        private func insertionIndex(
            of entry: JobFile
        ) -> Int {
            var low = 0
            var high = sortedNames.count
            while low < high {
                let middle = (low + high) / 2
                let other = entriesByName[
                    sortedNames[middle]]!
                if JobFile.isOrderedBefore(other, entry) {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low
        }

        mutating func insert(_ entry: JobFile) {
            if entriesByName[entry.name] != nil {
                remove(name: entry.name)
            }
            entriesByName[entry.name] = entry
            sortedNames.insert(
                entry.name, at: insertionIndex(of: entry))
            namesByJobID[entry.jobID, default: []]
                .append(entry.name)
            var pageNames =
                namesByPage[entry.pageKey] ?? []
            let pageIndex = pageNames.firstIndex {
                guard let other = entriesByName[$0]
                else { return false }
                return JobFile.isOrderedBefore(
                    entry, other)
            } ?? pageNames.count
            pageNames.insert(entry.name, at: pageIndex)
            namesByPage[entry.pageKey] = pageNames
            namesBySite[entry.siteID, default: []]
                .append(entry.name)
        }

        @discardableResult
        mutating func remove(name: String) -> JobFile? {
            guard let entry = entriesByName[name]
            else { return nil }
            // Position first: the search reads the
            // entries the sorted names point at.
            let position = insertionIndex(of: entry)
            entriesByName[name] = nil
            if position < sortedNames.count,
               sortedNames[position] == name {
                sortedNames.remove(at: position)
            } else if let found = sortedNames
                .firstIndex(of: name) {
                sortedNames.remove(at: found)
            }
            func drop(
                _ names: inout [String: [String]],
                key: String
            ) {
                names[key]?.removeAll { $0 == name }
                if names[key]?.isEmpty == true {
                    names[key] = nil
                }
            }
            drop(&namesByJobID, key: entry.jobID)
            drop(&namesByPage, key: entry.pageKey)
            drop(&namesBySite, key: entry.siteID)
            return entry
        }

        mutating func insertFailure(name: String) {
            failureNames.insert(name)
            if let siteID = NovelExtractionQueueStore
                .failureSiteID(inName: name) {
                failureNamesBySite[siteID, default: []]
                    .insert(name)
            }
        }

        mutating func removeFailure(name: String) {
            failureNames.remove(name)
            if let siteID = NovelExtractionQueueStore
                .failureSiteID(inName: name) {
                failureNamesBySite[siteID]?.remove(name)
                if failureNamesBySite[siteID]?
                    .isEmpty == true {
                    failureNamesBySite[siteID] = nil
                }
            }
        }
    }

    private nonisolated(unsafe) static var index: Index?
    private nonisolated(unsafe) static var
        indexNeedsReload = false
    private nonisolated(unsafe) static var
        maximumPendingCount = 0
    /// Update-check jobs removed since the
    /// queue last drained this set, so the
    /// pending-judgement cleanup that needs
    /// the whole present set runs only when
    /// such a job actually went, not after
    /// every finished job.
    private nonisolated(unsafe) static var
        removedUpdateCheckJobIDs: Set<UUID> = []
    /// The state in which a claim that found
    /// nothing last re-read the directory, so
    /// polling an empty or unreadable queue
    /// does not re-read it every poll.
    private nonisolated(unsafe) static var
        lastEmptyReloadKey: String?
    /// Job files that could not be read in this
    /// launch, disabled in memory only. The file,
    /// the saved page and any body text stay
    /// exactly as they are; the job is skipped
    /// for this launch so its waiters and the
    /// queue itself cannot stall forever, and a
    /// later launch retries it if the file reads
    /// then. Guarded by `lock` like the index.
    private nonisolated(unsafe) static var
        disabledUnreadableJobIDs: Set<UUID> = []

    private static func notePendingCountLocked() {
        maximumPendingCount = max(
            maximumPendingCount,
            index?.currentCount ?? 0)
    }

    /// Rebuilds the in-memory list from the
    /// directory: the one place file names are
    /// enumerated, parsed and sorted. Jobs
    /// that were in the old list and are gone
    /// now were finished or removed by
    /// another process; update-check ones are
    /// remembered for the pending-judgement
    /// cleanup. A job file that cannot be
    /// read stays in the list and on disk,
    /// exactly as before.
    private static func rebuildIndexLocked(
        revision: Int64
    ) {
        let names = listNamesLocked()
        let entries = names
            .compactMap(parseJobFileName)
            .sorted(by: JobFile.isOrderedBefore)
        let failures = names.filter {
            $0.hasPrefix("failure_")
                && $0.hasSuffix(".json")
        }
        let rebuilt = Index(
            entries: entries, failureNames: failures,
            revision: revision)
        if let old = index {
            for (jobID, oldNames) in old.namesByJobID
            where rebuilt.namesByJobID[jobID] == nil {
                let wasUpdateCheck = oldNames.contains {
                    old.entriesByName[$0]?.kind
                        == NovelExtractionJob.Kind
                            .updateCheck.rawValue
                }
                if wasUpdateCheck,
                   let id = UUID(uuidString: jobID) {
                    removedUpdateCheckJobIDs.insert(id)
                }
            }
        }
        index = rebuilt
        indexNeedsReload = false
        notePendingCountLocked()
    }

    /// The entrance every queue operation
    /// takes under `lock`: migrate if needed,
    /// read the meta record, and (re)build the
    /// in-memory list when this process has
    /// none yet, when migration just ran, or
    /// when the meta queue revision moved —
    /// another process added, replaced or
    /// removed a job or failure record. In
    /// the steady state this is one small
    /// meta read and no directory listing.
    private static func prepareLocked(
        forceReload: Bool = false
    ) -> Meta {
        let meta = migrateIfNeededLocked()
            ?? loadMetaLocked()
        let revision = meta.queueRevision ?? 0
        if forceReload || indexNeedsReload
            || index == nil
            || index!.revision != revision {
            rebuildIndexLocked(revision: revision)
        }
        return meta
    }

    /// Marks a queue change this process made
    /// in the meta record the caller is about
    /// to save, and in the in-memory list, so
    /// other processes re-read on their next
    /// operation and this one does not. If
    /// the save fails, the next operation here
    /// sees the older revision on disk and
    /// re-reads, so the list heals itself.
    private static func bumpRevisionLocked(
        _ meta: inout Meta
    ) {
        meta.queueRevision =
            (meta.queueRevision ?? 0) + 1
        index?.revision = meta.queueRevision!
    }

    /// Identifies the state a nothing-to-claim
    /// re-read already covered.
    private static func emptyReloadKey(
        meta: Meta
    ) -> String {
        "\(meta.queueRevision ?? 0)"
            + "|\(meta.nextSequence)"
            + "|\(meta.claimOwner ?? "")"
            + "|\(meta.claimJobID?.uuidString ?? "")"
            + "|\(index?.sortedNames.count ?? 0)"
    }

    private static func readFileLocked<T: Decodable>(
        _ type: T.Type, name: String
    ) -> T? {
        guard let directory = ensureDirectoryLocked(),
              let data = try? Data(contentsOf:
                  directory.appendingPathComponent(name))
        else { return nil }
        return StoredJSON.decode(type, from: data)
    }

    @discardableResult
    private static func writeFileLocked<T: Encodable>(
        _ value: T, name: String
    ) -> Bool {
        guard let directory = ensureDirectoryLocked(),
              let data = StoredJSON.encode(value)
        else { return false }
        do {
            try data.write(
                to: directory.appendingPathComponent(name),
                options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func fileExistsLocked(
        _ name: String
    ) -> Bool {
        guard let directory = ensureDirectoryLocked()
        else { return false }
        return FileManager.default.fileExists(
            atPath: directory
                .appendingPathComponent(name).path)
    }

    private static func deleteFileLocked(_ name: String) {
        guard let directory = ensureDirectoryLocked()
        else { return }
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent(name))
    }

    private static func loadMetaLocked() -> Meta {
        readFileLocked(Meta.self, name: "meta.json")
            ?? Meta()
    }

    private static func saveMetaLocked(_ meta: Meta) {
        writeFileLocked(meta, name: "meta.json")
    }

    /// Writes one job's file, removing its old
    /// file when the name changed (a coalesced
    /// job whose priority rose). The new file
    /// lands before the old one goes, so an
    /// interruption leaves the job queued,
    /// never lost. The caller updates the
    /// in-memory list only when this returns
    /// true, so a failed write leaves the list
    /// matching the files that stand.
    @discardableResult
    private static func writeJobLocked(
        _ job: NovelExtractionJob,
        replacingName oldName: String? = nil
    ) -> Bool {
        let name = jobFileName(job)
        guard writeFileLocked(job, name: name)
        else { return false }
        if let oldName, oldName != name {
            deleteFileLocked(oldName)
        }
        return true
    }

    /// Puts a job whose file was just written
    /// into the in-memory list, replacing the
    /// entry of the file it superseded.
    private static func indexWrittenJobLocked(
        _ job: NovelExtractionJob,
        replacingName oldName: String? = nil
    ) {
        if let oldName {
            index?.remove(name: oldName)
        }
        if let entry = parseJobFileName(
            jobFileName(job)) {
            index?.insert(entry)
        }
        notePendingCountLocked()
    }

    private static func readJobLocked(
        _ file: JobFile
    ) -> NovelExtractionJob? {
        readFileLocked(
            NovelExtractionJob.self, name: file.name)
    }

    /// Marks one unreadable job disabled for
    /// this launch. Nothing is deleted: the job
    /// file, saved page and body text remain,
    /// and only this launch skips the job. An
    /// update-check job also joins the removed
    /// set so its pending-judgement registration
    /// is cleared and the next update can fetch
    /// and judge again.
    @discardableResult
    private static func markUnreadableLocked(
        _ file: JobFile
    ) -> Bool {
        guard let jobID = UUID(uuidString: file.jobID),
              disabledUnreadableJobIDs
                .insert(jobID).inserted
        else { return false }
        if file.kind == NovelExtractionJob.Kind
            .updateCheck.rawValue {
            removedUpdateCheckJobIDs.insert(jobID)
        }
        PageDiagnostic.record(
            "抽出キュー 読めないジョブを今回だけ無効化"
                + " 理由=ジョブファイルを読めない"
                + " 影響=このジョブの抽出・判定だけ見送り"
                + " 保存ページと本文は残る")
        return true
    }

    static func isDisabledUnreadable(
        jobID: UUID
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return disabledUnreadableJobIDs.contains(jobID)
    }

    /// One-time move from the legacy whole-queue
    /// document to per-job files. Every waiting
    /// job and failure record is written as its
    /// own file first and the meta record last,
    /// so an interruption simply retries the
    /// same idempotent writes next time; the
    /// legacy document itself is never deleted
    /// or rewritten. Once the meta record
    /// exists the legacy document is ignored.
    /// Returns the meta record as it stands —
    /// the one already there, or the migrated
    /// one — so callers read it once; nil only
    /// when there is no directory to read.
    @discardableResult
    private static func migrateIfNeededLocked()
        -> Meta? {
        guard ensureDirectoryLocked() != nil
        else { return nil }
        if let meta = readFileLocked(
            Meta.self, name: "meta.json") {
            return meta
        }
        let legacy = StoredJSON.load(
            State.self, key: legacyKey,
            defaults: legacyDefaults) ?? State()
        for job in legacy.jobs {
            writeJobLocked(job)
        }
        for failure in legacy.failures {
            writeFileLocked(
                failure,
                name: failureFileName(
                    siteID: failure.siteID,
                    normalizedURL: failure.normalizedURL))
        }
        let meta = Meta(
            nextSequence: legacy.nextSequence,
            claimOwner: legacy.claimOwner,
            claimJobID: legacy.claimJobID,
            claimExpiresAt: legacy.claimExpiresAt)
        saveMetaLocked(meta)
        // Files appeared outside the in-memory
        // list's own updates; the next prepared
        // operation re-reads the directory.
        indexNeedsReload = true
        return meta
    }

    /// Every waiting job in claim order. Reads
    /// every job file: for backup and other
    /// whole-queue operations only, never per
    /// page. A whole-queue read re-reads the
    /// directory first, so it also refreshes
    /// the in-memory list from the files as
    /// they stand, other processes included.
    static func jobs() -> [NovelExtractionJob] {
        lock.lock()
        defer { lock.unlock() }
        _ = prepareLocked(forceReload: true)
        return (index?.sortedNames ?? []).compactMap {
            index?.entriesByName[$0]
                .flatMap(readJobLocked)
        }
    }

    /// Every failure record. Whole-queue
    /// operation (backup), like `jobs()`.
    static func failures()
        -> [NovelExtractionFailureRecord] {
        lock.lock()
        defer { lock.unlock() }
        _ = prepareLocked(forceReload: true)
        return (index?.failureNames ?? []).compactMap {
            readFileLocked(
                NovelExtractionFailureRecord.self,
                name: $0)
        }
    }

    /// The pending count for diagnostics: the
    /// current count and the largest seen
    /// since the last reset (see
    /// `PendingCounts`). Reading it checks the
    /// meta revision like any other operation,
    /// so a queue another process grew is
    /// counted after the re-read that check
    /// triggers.
    static var pendingCounts: PendingCounts {
        lock.lock()
        defer { lock.unlock() }
        _ = prepareLocked()
        return PendingCounts(
            current: index?.currentCount ?? 0,
            maximum: maximumPendingCount)
    }

    /// Extracting and waiting counted apart, for
    /// the thermal diagnostic: the serial queue
    /// extracts at most one job, the claimed one
    /// whose claim has not expired; the rest of
    /// the pending count is waiting. The existing
    /// `pendingCounts.current` stays the sum, as
    /// the bulk-end diagnostic has always read it.
    struct ActivityCounts: Equatable {
        var running: Int
        var waiting: Int
    }

    static var activityCounts: ActivityCounts {
        lock.lock()
        defer { lock.unlock() }
        let meta = prepareLocked()
        let current = index?.currentCount ?? 0
        var running = 0
        if let claimJobID = meta.claimJobID,
           let expires = meta.claimExpiresAt,
           expires > Date(),
           index?.namesByJobID[
               claimJobID.uuidString] != nil {
            running = 1
        }
        return ActivityCounts(
            running: running,
            waiting: max(0, current - running))
    }

    /// Starts a fresh peak measurement: the
    /// maximum becomes the current count.
    static func resetMaximumPendingJobCount() {
        lock.lock()
        defer { lock.unlock() }
        _ = prepareLocked()
        maximumPendingCount =
            index?.currentCount ?? 0
    }

    static func failure(
        siteID: UUID, pageURL: URL
    ) -> NovelExtractionFailureRecord? {
        let normalizedURL =
            PageArchiveStore.normalizedURLKey(pageURL)
        lock.lock()
        defer { lock.unlock() }
        migrateIfNeededLocked()
        guard let record = readFileLocked(
            NovelExtractionFailureRecord.self,
            name: failureFileName(
                siteID: siteID,
                normalizedURL: normalizedURL)),
              record.siteID == siteID,
              record.normalizedURL == normalizedURL
        else { return nil }
        return record
    }

    /// Failure keys for one work's contents:
    /// only those sites' failure files are read.
    static func failureKeys(
        siteIDs: Set<UUID>
    ) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        _ = prepareLocked()
        var names: Set<String> = []
        for siteID in siteIDs {
            names.formUnion(
                index?.failureNamesBySite[
                    siteID.uuidString] ?? [])
        }
        return Set(names.compactMap {
            readFileLocked(
                NovelExtractionFailureRecord.self,
                name: $0)?.normalizedURL
        })
    }

    /// The waiting or running job for one page
    /// and kind, reading only matching files.
    static func job(
        kind: NovelExtractionJob.Kind,
        siteID: UUID, normalizedURL: String
    ) -> NovelExtractionJob? {
        let key = pageKey(
            kind: kind.rawValue,
            siteID: siteID.uuidString,
            urlHash: urlHash(normalizedURL))
        lock.lock()
        defer { lock.unlock() }
        _ = prepareLocked()
        for name in index?.namesByPage[key] ?? [] {
            guard let file = index?.entriesByName[name],
                  let job = readJobLocked(file),
                  job.kind == kind,
                  job.siteID == siteID,
                  job.normalizedURL == normalizedURL
            else { continue }
            return job
        }
        return nil
    }

    /// The queued update-check job for one site
    /// whose target page is `targetURL`, reading
    /// only that site's update-check files.
    static func updateCheckJob(
        siteID: UUID, targetURL: URL
    ) -> NovelExtractionJob? {
        let targetKey =
            PageArchiveStore.normalizedURLKey(targetURL)
        lock.lock()
        defer { lock.unlock() }
        _ = prepareLocked()
        let files = (index?.namesBySite[
            siteID.uuidString] ?? [])
            .compactMap { index?.entriesByName[$0] }
            .filter {
                $0.kind == NovelExtractionJob.Kind
                    .updateCheck.rawValue
            }
            .sorted(by: JobFile.isOrderedBefore)
        for file in files {
            guard let job = readJobLocked(file),
                  let target = job.targetURLString
                      .flatMap(URL.init(string:))
            else { continue }
            if PageArchiveStore
                .normalizedURLKey(target) == targetKey {
                return job
            }
        }
        return nil
    }

    static func jobIDs() -> Set<UUID> {
        lock.lock()
        defer { lock.unlock() }
        _ = prepareLocked()
        guard let index else { return [] }
        return Set(index.namesByJobID.keys
            .compactMap(UUID.init(uuidString:)))
    }

    static func contains(jobID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        _ = prepareLocked()
        return index?.namesByJobID[
            jobID.uuidString] != nil
    }

    /// Which of `candidates` are no longer in
    /// the queue, checked against the
    /// in-memory list in one pass over the
    /// candidates only, so answering waiters
    /// after each finished job does not build
    /// the whole present set.
    static func missingJobIDs(
        from candidates: Set<UUID>
    ) -> Set<UUID> {
        lock.lock()
        defer { lock.unlock() }
        _ = prepareLocked()
        return candidates.filter {
            index?.namesByJobID[$0.uuidString] == nil
                || disabledUnreadableJobIDs.contains($0)
        }
    }

    /// Update-check jobs removed since the
    /// last drain. Call after
    /// `missingJobIDs(from:)`, whose revision
    /// check is what notices another
    /// process's removals and records them
    /// here.
    static func drainRemovedUpdateCheckJobIDs()
        -> Set<UUID> {
        lock.lock()
        defer { lock.unlock() }
        let drained = removedUpdateCheckJobIDs
        removedUpdateCheckJobIDs = []
        return drained
    }

    static func hasJobs() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        _ = prepareLocked()
        return !(index?.sortedNames.isEmpty ?? true)
    }

    /// Queues a job, coalescing with a waiting job
    /// for the same page and kind. A running job
    /// is not coalesced into when the archive or
    /// the force-retry request differs: a follow-up
    /// queues behind it, so the newer save is the
    /// one that finally stands.
    @discardableResult
    static func enqueue(
        _ job: NovelExtractionJob
    ) -> NovelExtractionJob {
        lock.lock()
        defer { lock.unlock() }
        var meta = prepareLocked()
        var job = job
        let hash = urlHash(job.normalizedURL)
        let key = pageKey(
            kind: job.kind.rawValue,
            siteID: job.siteID.uuidString,
            urlHash: hash)
        // This page's jobs in claim order: the
        // first waiting one coalesces, exactly
        // as the first matching file did.
        let pageFiles = (index?.namesByPage[key] ?? [])
            .compactMap { index?.entriesByName[$0] }
        if let file = pageFiles.first(where: {
            $0.jobID != meta.claimJobID?.uuidString
        }), var existing = readJobLocked(file),
           existing.kind == job.kind,
           existing.siteID == job.siteID,
           existing.normalizedURL == job.normalizedURL {
            let oldStaged = existing.stagedArchiveFileName
            existing.priority = min(
                existing.priority, job.priority)
            existing.forceRetry = existing.forceRetry
                || job.forceRetry
            existing.siteTitle = job.siteTitle
                ?? existing.siteTitle
            existing.registeredURLString =
                job.registeredURLString
                ?? existing.registeredURLString
            existing.pageURLString = job.pageURLString
            existing.itemOverride = job.itemOverride
                ?? existing.itemOverride
            // The coalesced job now stands for the
            // newer operation, so its generation is
            // the newer one; keeping the older would
            // discard a save made after a clear.
            if job.clearGeneration != nil {
                existing.clearGeneration =
                    job.clearGeneration
            }
            if job.archiveFingerprint != nil {
                existing.archiveFingerprint =
                    job.archiveFingerprint
            }
            if job.kind == .updateCheck {
                existing.stagedArchiveFileName =
                    job.stagedArchiveFileName
                existing.targetURLString =
                    job.targetURLString
                existing.etag = job.etag
                existing.lastModified = job.lastModified
                existing.heldHasArchive =
                    job.heldHasArchive
                existing.heldHasNovelText =
                    job.heldHasNovelText
                existing.heldHTMLFingerprint =
                    job.heldHTMLFingerprint
                existing.heldNovelTextFingerprint =
                    job.heldNovelTextFingerprint
                existing.heldPreviousURLString =
                    job.heldPreviousURLString
                existing.heldNextURLString =
                    job.heldNextURLString
                existing.linksPreviousURLString =
                    job.linksPreviousURLString
                existing.linksNextURLString =
                    job.linksNextURLString
                existing.readingURLString =
                    job.readingURLString
                existing.updateGeneration =
                    job.updateGeneration
                if let oldStaged,
                   oldStaged != job.stagedArchiveFileName {
                    removeStagedArchiveLocked(oldStaged)
                }
            }
            if writeJobLocked(
                existing, replacingName: file.name) {
                indexWrittenJobLocked(
                    existing, replacingName: file.name)
                bumpRevisionLocked(&meta)
                saveMetaLocked(meta)
            }
            return existing
        }
        if let claimJobID = meta.claimJobID,
           let file = pageFiles.first(where: {
               $0.jobID == claimJobID.uuidString
           }),
           let running = readJobLocked(file),
           running.kind == job.kind,
           running.siteID == job.siteID,
           running.normalizedURL == job.normalizedURL,
           job.kind == .savedPage,
           !job.forceRetry,
           job.archiveFingerprint == nil
               || job.archiveFingerprint
                   == running.archiveFingerprint {
            return running
        }
        job.sequence = meta.nextSequence
        meta.nextSequence += 1
        // The job file lands before the sequence
        // record: an interruption between them
        // reuses the sequence for a later job
        // (claim order then falls to the job ID)
        // and loses nothing. The revision bump
        // rides in the same record, so another
        // process re-reads its list and sees
        // this job on its next operation.
        if writeJobLocked(job) {
            indexWrittenJobLocked(job)
        }
        bumpRevisionLocked(&meta)
        saveMetaLocked(meta)
        return job
    }

    /// Claims the next job for this process. The
    /// claim is shared through the meta record
    /// so the foreground and a background
    /// Shortcut action do not extract in
    /// parallel; it expires on the domain-lease
    /// setting and is renewed while the job
    /// runs, so a killed process does not hold
    /// the queue forever and the
    /// fetched-but-unfinished job resumes.
    static func claimNext(
        owner: String, leaseSeconds: TimeInterval
    ) -> NovelExtractionJob? {
        lock.lock()
        defer { lock.unlock() }
        var meta = prepareLocked()
        let now = Date()
        // Two passes at most: the in-memory
        // list, then — only when it held
        // nothing claimable — one re-read of
        // the directory. That re-read is the
        // safety net for a queue change whose
        // revision another process's meta save
        // overwrote in a race (the meta record
        // has no cross-process lock, as before):
        // a job added that way is still picked
        // up when this process next finds the
        // queue empty, instead of never. The
        // state key keeps polling an empty or
        // unreadable queue from re-reading the
        // directory on every poll.
        for pass in 0...1 {
            if let claimOwner = meta.claimOwner,
               claimOwner != owner,
               let expires = meta.claimExpiresAt,
               expires > now,
               let claimJobID = meta.claimJobID,
               index?.namesByJobID[
                   claimJobID.uuidString] != nil {
                return nil
            }
            // A job file that cannot be read is
            // left in place, never deleted here;
            // the next readable job is claimed
            // instead, so one damaged file cannot
            // stall the queue.
            var next: NovelExtractionJob?
            for name in index?.sortedNames ?? [] {
                guard let file =
                    index?.entriesByName[name]
                else { continue }
                if let jobID = UUID(
                    uuidString: file.jobID),
                   disabledUnreadableJobIDs
                    .contains(jobID) {
                    continue
                }
                if let job = readJobLocked(file) {
                    next = job
                    break
                }
                markUnreadableLocked(file)
            }
            if let next {
                meta.claimOwner = owner
                meta.claimJobID = next.id
                meta.claimExpiresAt = now
                    .addingTimeInterval(
                        max(1, leaseSeconds))
                saveMetaLocked(meta)
                return next
            }
            if pass == 0 {
                let key = emptyReloadKey(meta: meta)
                if key != lastEmptyReloadKey {
                    lastEmptyReloadKey = key
                    rebuildIndexLocked(
                        revision:
                            meta.queueRevision ?? 0)
                    continue
                }
            }
            meta.claimOwner = nil
            meta.claimJobID = nil
            meta.claimExpiresAt = nil
            saveMetaLocked(meta)
            // The cleared claim is the state the
            // next poll sees; record it as
            // already re-read so that poll does
            // not re-read again.
            lastEmptyReloadKey =
                emptyReloadKey(meta: meta)
            return nil
        }
        return nil
    }

    static func renewClaim(
        owner: String, jobID: UUID,
        leaseSeconds: TimeInterval
    ) {
        lock.lock()
        defer { lock.unlock() }
        // Renewing changes no job, so it does
        // not prepare or re-read the list; the
        // queue revision is carried through
        // the save unchanged.
        var meta = migrateIfNeededLocked()
            ?? loadMetaLocked()
        guard meta.claimOwner == owner,
              meta.claimJobID == jobID else { return }
        meta.claimExpiresAt = Date()
            .addingTimeInterval(max(1, leaseSeconds))
        saveMetaLocked(meta)
    }

    static func hasClaimableWork(owner: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let meta = prepareLocked()
        if index?.sortedNames.isEmpty ?? true {
            // Same safety re-read as a claim that
            // finds nothing, under the same
            // state key, so asking repeatedly
            // about an empty queue stays cheap.
            let key = emptyReloadKey(meta: meta)
            if key != lastEmptyReloadKey {
                lastEmptyReloadKey = key
                rebuildIndexLocked(
                    revision: meta.queueRevision ?? 0)
            }
        }
        guard !(index?.sortedNames.isEmpty ?? true)
        else { return false }
        if let claimOwner = meta.claimOwner,
           claimOwner != owner,
           let expires = meta.claimExpiresAt,
           expires > Date(),
           let claimJobID = meta.claimJobID,
           index?.namesByJobID[
               claimJobID.uuidString] != nil {
            return false
        }
        // Claimable means a readable job this
        // launch has not disabled, not merely a
        // job file name standing in the list.
        for name in index?.sortedNames ?? [] {
            guard let file = index?.entriesByName[name]
            else { continue }
            if let jobID = UUID(uuidString: file.jobID),
               disabledUnreadableJobIDs.contains(jobID) {
                continue
            }
            if readJobLocked(file) != nil {
                return true
            }
            markUnreadableLocked(file)
        }
        return false
    }

    /// Whether the queue loop should stay alive:
    /// a readable job stands, or another process
    /// holds an unexpired claim on one. Only
    /// unreadable / disabled jobs standing means
    /// the loop ends instead of polling forever;
    /// their files remain for a later launch.
    static func hasRunnableOrClaimedWork(
        owner: String
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let meta = prepareLocked()
        if let claimOwner = meta.claimOwner,
           claimOwner != owner,
           let expires = meta.claimExpiresAt,
           expires > Date(),
           let claimJobID = meta.claimJobID,
           !disabledUnreadableJobIDs
               .contains(claimJobID),
           index?.namesByJobID[
               claimJobID.uuidString] != nil {
            return true
        }
        for name in index?.sortedNames ?? [] {
            guard let file = index?.entriesByName[name]
            else { continue }
            if let jobID = UUID(uuidString: file.jobID),
               disabledUnreadableJobIDs.contains(jobID) {
                continue
            }
            if readJobLocked(file) != nil {
                return true
            }
            markUnreadableLocked(file)
        }
        return false
    }

    /// Removes a finished job and records or
    /// clears its failure: that job's file, its
    /// failure file and the meta record only.
    static func finish(
        job: NovelExtractionJob,
        result: NovelExtractionResult
    ) {
        lock.lock()
        defer { lock.unlock() }
        var meta = prepareLocked()
        // Every file of this job goes, including
        // a second file left by an interrupted
        // replacement.
        for name in index?.namesByJobID[
            job.id.uuidString] ?? [] {
            deleteFileLocked(name)
            index?.remove(name: name)
        }
        if job.kind == .updateCheck {
            removedUpdateCheckJobIDs.insert(job.id)
        }
        if meta.claimJobID == job.id {
            meta.claimOwner = nil
            meta.claimJobID = nil
            meta.claimExpiresAt = nil
        }
        if let staged = job.stagedArchiveFileName {
            removeStagedArchiveLocked(staged)
        }
        switch result.outcome {
        case .extracted, .contentsRecorded,
             .updateFresh, .updateCache:
            if result.signature == nil {
                deleteFailureLocked(
                    siteID: job.siteID,
                    normalizedURL: job.normalizedURL)
            } else if let signature = result.signature {
                upsertFailureLocked(
                    job: job, signature: signature)
            }
        case .failed:
            if let signature = result.signature {
                upsertFailureLocked(
                    job: job, signature: signature)
            }
        case .login, .notApplicable, .noArchive,
             .superseded, .updateFailed:
            break
        }
        // The job (and maybe its failure record)
        // left the queue: other processes
        // re-read their list on their next
        // operation. The claim clearing rides
        // in the same meta save as before.
        bumpRevisionLocked(&meta)
        saveMetaLocked(meta)
    }

    private static func deleteFailureLocked(
        siteID: UUID, normalizedURL: String
    ) {
        let name = failureFileName(
            siteID: siteID, normalizedURL: normalizedURL)
        guard let record = readFileLocked(
            NovelExtractionFailureRecord.self, name: name),
              record.siteID == siteID,
              record.normalizedURL == normalizedURL
        else { return }
        deleteFileLocked(name)
        index?.removeFailure(name: name)
    }

    private static func upsertFailureLocked(
        job: NovelExtractionJob,
        signature: NovelExtractionSettingsSignature
    ) {
        let name = failureFileName(
            siteID: job.siteID,
            normalizedURL: job.normalizedURL)
        let existing = readFileLocked(
            NovelExtractionFailureRecord.self, name: name)
        let record = NovelExtractionFailureRecord(
            id: existing?.id ?? UUID(),
            siteID: job.siteID,
            siteTitle: job.siteTitle,
            registeredURLString:
                job.registeredURLString,
            pageURLString: job.pageURLString,
            normalizedURL: job.normalizedURL,
            signature: signature,
            failedAt: Date())
        if writeFileLocked(record, name: name) {
            index?.insertFailure(name: name)
        }
    }

    /// Deletes the given job and failure files,
    /// with their staged archives, takes them
    /// out of the in-memory list, and clears a
    /// claim whose job went. Only the given
    /// job files are read (for their staged
    /// archive names). The revision bump is
    /// left in `meta` for the caller to save,
    /// so a restore that removes and then
    /// writes saves the meta record once per
    /// stage; returns whether anything was
    /// removed.
    @discardableResult
    private static func removeLocked(
        entries: [JobFile],
        failureNames: [String],
        meta: inout Meta
    ) -> Bool {
        var removedJobIDs: Set<String> = []
        for file in entries {
            if let job = readJobLocked(file),
               let staged = job.stagedArchiveFileName {
                removeStagedArchiveLocked(staged)
            }
            deleteFileLocked(file.name)
            index?.remove(name: file.name)
            removedJobIDs.insert(file.jobID)
            if file.kind == NovelExtractionJob.Kind
                .updateCheck.rawValue,
               let id = UUID(uuidString: file.jobID) {
                removedUpdateCheckJobIDs.insert(id)
            }
        }
        for name in failureNames {
            deleteFileLocked(name)
            index?.removeFailure(name: name)
        }
        if let claimJobID = meta.claimJobID,
           removedJobIDs.contains(claimJobID.uuidString) {
            meta.claimOwner = nil
            meta.claimJobID = nil
            meta.claimExpiresAt = nil
        }
        let removedAny = !entries.isEmpty
            || !failureNames.isEmpty
        if removedAny {
            bumpRevisionLocked(&meta)
        }
        return removedAny
    }

    /// The in-memory entries for `names`, in
    /// the order given.
    private static func entriesLocked(
        names: [String]
    ) -> [JobFile] {
        names.compactMap { index?.entriesByName[$0] }
    }

    static func removeForSites(_ siteIDs: Set<UUID>) {
        guard !siteIDs.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var meta = prepareLocked()
        var names: [String] = []
        var failureNames: Set<String> = []
        for siteID in siteIDs {
            names += index?.namesBySite[
                siteID.uuidString] ?? []
            failureNames.formUnion(
                index?.failureNamesBySite[
                    siteID.uuidString] ?? [])
        }
        if removeLocked(
            entries: entriesLocked(names: names),
            failureNames: Array(failureNames),
            meta: &meta) {
            saveMetaLocked(meta)
        }
        notifyJobsChanged()
    }

    static func cancelAll() {
        lock.lock()
        defer { lock.unlock() }
        var meta = prepareLocked()
        if removeLocked(
            entries: entriesLocked(
                names: index?.sortedNames ?? []),
            failureNames: Array(
                index?.failureNames ?? []),
            meta: &meta) {
            saveMetaLocked(meta)
        }
        notifyJobsChanged()
    }

    static func cancelExcept(siteIDs kept: Set<UUID>) {
        let ids = Set(kept.map(\.uuidString))
        lock.lock()
        defer { lock.unlock() }
        var meta = prepareLocked()
        // Keeping a set of sites is a
        // whole-queue operation by nature; it
        // walks the in-memory list, never the
        // directory.
        let entries = entriesLocked(
            names: index?.sortedNames ?? [])
            .filter { !ids.contains($0.siteID) }
        var keptFailureNames: Set<String> = []
        for siteID in ids {
            keptFailureNames.formUnion(
                index?.failureNamesBySite[siteID] ?? [])
        }
        let failureNames = (index?.failureNames ?? [])
            .subtracting(keptFailureNames)
        if removeLocked(
            entries: entries,
            failureNames: Array(failureNames),
            meta: &meta) {
            saveMetaLocked(meta)
        }
        notifyJobsChanged()
    }

    /// Saved pages deleted page by page: their
    /// queued extraction and failure records go
    /// with them, so a deleted page is not
    /// extracted back or marked failed afterwards.
    static func removePages(
        siteIDs: Set<UUID>, pageURLs: [URL]
    ) {
        guard !siteIDs.isEmpty, !pageURLs.isEmpty
        else { return }
        let normalizedURLs = Set(pageURLs.map(
            PageArchiveStore.normalizedURLKey))
        lock.lock()
        defer { lock.unlock() }
        var meta = prepareLocked()
        var names: [String] = []
        var failureNames: [String] = []
        for siteID in siteIDs {
            for normalizedURL in normalizedURLs {
                let hash = urlHash(normalizedURL)
                for kind in [
                    NovelExtractionJob.Kind.savedPage,
                    NovelExtractionJob.Kind.updateCheck,
                ] {
                    names += index?.namesByPage[pageKey(
                        kind: kind.rawValue,
                        siteID: siteID.uuidString,
                        urlHash: hash)] ?? []
                }
                let failureName = failureFileName(
                    siteID: siteID,
                    normalizedURL: normalizedURL)
                // The name is deterministic, so a
                // failure file the list somehow
                // missed is still removed with
                // its page.
                if index?.failureNames
                    .contains(failureName) == true
                    || fileExistsLocked(failureName) {
                    failureNames.append(failureName)
                }
            }
        }
        if removeLocked(
            entries: entriesLocked(names: names),
            failureNames: failureNames,
            meta: &meta) {
            saveMetaLocked(meta)
        }
        notifyJobsChanged()
    }

    // MARK: - Staged update archives

    static var stagedDirectory: URL? {
        FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask).first?
            .appendingPathComponent(
                "NovelExtractionQueue",
                isDirectory: true)
    }

    static func stageArchive(
        _ data: Data, jobID: UUID
    ) -> String? {
        guard let directory = stagedDirectory
        else { return nil }
        let name = jobID.uuidString + ".webarchive"
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true)
            try data.write(
                to: directory.appendingPathComponent(name),
                options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    static func stagedArchiveData(
        fileName: String?
    ) -> Data? {
        guard let fileName,
              !fileName.contains("/"),
              !fileName.contains("\\"),
              let directory = stagedDirectory
        else { return nil }
        return try? Data(contentsOf:
            directory.appendingPathComponent(fileName))
    }

    private static func removeStagedArchiveLocked(
        _ fileName: String
    ) {
        guard !fileName.contains("/"),
              !fileName.contains("\\"),
              let directory = stagedDirectory
        else { return }
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent(fileName))
    }

    // MARK: - Backup

    static func backupJobs(
        sites: [LinkItem]
    ) -> [SavedPageBackupManifest.NovelExtractionJob] {
        let sitesByID = Dictionary(
            sites.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        // Update-check jobs stage their fetched
        // archive in a file that does not travel;
        // without it the judgement cannot resume,
        // so only saved-page jobs travel. The next
        // update after a restore fetches again.
        return jobs().filter { $0.kind == .savedPage }
            .map { job in
                let site = sitesByID[job.siteID]
                return SavedPageBackupManifest
                    .NovelExtractionJob(
                        siteID: job.siteID,
                        siteTitle: site?.title
                            ?? job.siteTitle,
                        siteURLString: site?.urlString
                            ?? job.registeredURLString,
                        pageURLString: job.pageURLString,
                        normalizedURL: job.normalizedURL,
                        priorityRawValue:
                            job.priority.rawValue,
                        sequence: job.sequence,
                        queuedAt: job.createdAt,
                        forceRetry: job.forceRetry,
                        archiveFingerprint:
                            job.archiveFingerprint,
                        itemOverride: job.itemOverride)
            }
    }

    static func backupFailures(
        sites: [LinkItem]
    ) -> [SavedPageBackupManifest
        .NovelExtractionFailure] {
        let sitesByID = Dictionary(
            sites.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        return failures().map { failure in
            let site = sitesByID[failure.siteID]
            return SavedPageBackupManifest
                .NovelExtractionFailure(
                    siteID: failure.siteID,
                    siteTitle: site?.title
                        ?? failure.siteTitle,
                    siteURLString: site?.urlString
                        ?? failure.registeredURLString,
                    pageURLString:
                        failure.pageURLString,
                    normalizedURL:
                        failure.normalizedURL,
                    signature: failure.signature,
                    failedAt: failure.failedAt)
        }
    }

    private static func mappedSite(
        siteID: UUID?, siteURLString: String?,
        sites: [LinkItem]
    ) -> LinkItem? {
        if let siteID,
           let site = sites.first(where: {
               $0.id == siteID
           }) {
            return site
        }
        guard let siteURLString,
              let siteURL = URL(string: siteURLString)
        else { return nil }
        let key = PageArchiveStore
            .normalizedPageKey(siteURL)
        return sites.first {
            $0.url.map {
                PageArchiveStore.normalizedPageKey($0)
                    == key
            } ?? false
        }
    }

    private static func restoredJobs(
        _ restored: [SavedPageBackupManifest
            .NovelExtractionJob],
        sites: [LinkItem],
        keepUnmappedSiteID: Bool,
        startingSequence: Int64
    ) -> [NovelExtractionJob] {
        var sequence = startingSequence
        var result: [NovelExtractionJob] = []
        for entry in restored.sorted(by: {
            $0.sequence < $1.sequence
        }) {
            guard let pageURL = URL(
                    string: entry.pageURLString),
                  ShareSiteStore.isSupportedScheme(pageURL)
            else { continue }
            let site = mappedSite(
                siteID: entry.siteID,
                siteURLString: entry.siteURLString,
                sites: sites)
            guard let siteID = site?.id
                    ?? (keepUnmappedSiteID
                        ? entry.siteID : nil)
            else { continue }
            var itemOverride = entry.itemOverride
            if let site {
                itemOverride?.id = site.id
            }
            result.append(NovelExtractionJob(
                id: UUID(),
                kind: .savedPage,
                priority: NovelExtractionPriority(
                    rawValue: entry.priorityRawValue)
                    ?? .normal,
                sequence: sequence,
                createdAt: entry.queuedAt ?? Date(),
                siteID: siteID,
                siteTitle: site?.title
                    ?? entry.siteTitle,
                registeredURLString: site?.urlString
                    ?? entry.siteURLString,
                pageURLString: entry.pageURLString,
                normalizedURL:
                    PageArchiveStore.normalizedURLKey(
                        pageURL),
                itemOverride: itemOverride,
                archiveFingerprint:
                    entry.archiveFingerprint,
                forceRetry: entry.forceRetry,
                clearGeneration: PageArchiveStore
                    .capturedGeneration(
                        of: PageArchiveStore
                            .saveToken())))
            sequence += 1
        }
        return result
    }

    private static func restoredFailures(
        _ restored: [SavedPageBackupManifest
            .NovelExtractionFailure],
        sites: [LinkItem],
        keepUnmappedSiteID: Bool
    ) -> [NovelExtractionFailureRecord] {
        restored.compactMap { entry in
            guard let pageURL = URL(
                    string: entry.pageURLString),
                  ShareSiteStore.isSupportedScheme(pageURL)
            else { return nil }
            let site = mappedSite(
                siteID: entry.siteID,
                siteURLString: entry.siteURLString,
                sites: sites)
            guard let siteID = site?.id
                    ?? (keepUnmappedSiteID
                        ? entry.siteID : nil)
            else { return nil }
            return NovelExtractionFailureRecord(
                id: UUID(),
                siteID: siteID,
                siteTitle: site?.title
                    ?? entry.siteTitle,
                registeredURLString: site?.urlString
                    ?? entry.siteURLString,
                pageURLString: entry.pageURLString,
                normalizedURL:
                    PageArchiveStore.normalizedURLKey(
                        pageURL),
                signature: entry.signature,
                failedAt: entry.failedAt)
        }
    }

    /// Replace restore, like 保存待ち: a recorded
    /// list becomes the queue as written (empty
    /// clears it); an unrecorded one (old backup)
    /// leaves the current records alone. The two
    /// lists are judged separately.
    static func replaceWithRestored(
        jobs restoredJobs: [SavedPageBackupManifest
            .NovelExtractionJob]?,
        failures restoredFailures:
            [SavedPageBackupManifest
                .NovelExtractionFailure]?,
        sites: [LinkItem]
    ) {
        lock.lock()
        defer { lock.unlock() }
        var meta = prepareLocked()
        if let restoredJobs {
            removeLocked(
                entries: entriesLocked(
                    names: index?.sortedNames ?? []),
                failureNames: [],
                meta: &meta)
            let jobs = self.restoredJobs(
                restoredJobs, sites: sites,
                keepUnmappedSiteID: true,
                startingSequence: meta.nextSequence)
            for job in jobs {
                if writeJobLocked(job) {
                    indexWrittenJobLocked(job)
                }
            }
            meta.nextSequence += Int64(jobs.count) + 1
            meta.claimOwner = nil
            meta.claimJobID = nil
            meta.claimExpiresAt = nil
            bumpRevisionLocked(&meta)
            saveMetaLocked(meta)
        }
        if let restoredFailures {
            let removed = removeLocked(
                entries: [],
                failureNames: Array(
                    index?.failureNames ?? []),
                meta: &meta)
            var changed = removed
            for failure in self.restoredFailures(
                restoredFailures, sites: sites,
                keepUnmappedSiteID: true) {
                let name = failureFileName(
                    siteID: failure.siteID,
                    normalizedURL:
                        failure.normalizedURL)
                if writeFileLocked(
                    failure, name: name) {
                    index?.insertFailure(name: name)
                    changed = true
                }
            }
            if changed {
                // `removeLocked` already bumped
                // when it removed something; the
                // writes above are the same stage,
                // so one save carries both. When
                // nothing was removed, bump now so
                // other processes re-read.
                if !removed {
                    bumpRevisionLocked(&meta)
                }
                saveMetaLocked(meta)
            }
        }
        if restoredJobs != nil {
            notifyJobsChanged()
        }
    }

    /// Add restore: only pages not already queued
    /// or marked failed join; what is here keeps
    /// its priority, settings record and order.
    static func addMissingRestored(
        jobs restoredJobs: [SavedPageBackupManifest
            .NovelExtractionJob]?,
        failures restoredFailures:
            [SavedPageBackupManifest
                .NovelExtractionFailure]?,
        sites: [LinkItem]
    ) {
        lock.lock()
        defer { lock.unlock() }
        var meta = prepareLocked()
        if let restoredJobs {
            // What is already queued, from the
            // in-memory list: a restore is a
            // whole-queue operation, but it still
            // does not enumerate the directory.
            let currentEntries = index.map {
                Array($0.entriesByName.values)
            } ?? []
            let currentKeys = Set(currentEntries.map {
                $0.siteID + "|" + $0.urlHash
            })
            let additions = self.restoredJobs(
                restoredJobs, sites: sites,
                keepUnmappedSiteID: false,
                startingSequence: meta.nextSequence)
                .filter {
                    !currentKeys.contains(
                        $0.siteID.uuidString + "|"
                            + urlHash($0.normalizedURL))
                }
            var written = false
            for job in additions {
                if writeJobLocked(job) {
                    indexWrittenJobLocked(job)
                    written = true
                }
            }
            meta.nextSequence +=
                Int64(additions.count) + 1
            if written {
                bumpRevisionLocked(&meta)
            }
            saveMetaLocked(meta)
        }
        if let restoredFailures {
            let currentNames = index?.failureNames ?? []
            var written = false
            for failure in self.restoredFailures(
                restoredFailures, sites: sites,
                keepUnmappedSiteID: false) {
                let name = failureFileName(
                    siteID: failure.siteID,
                    normalizedURL: failure.normalizedURL)
                if !currentNames.contains(name),
                   writeFileLocked(failure, name: name) {
                    index?.insertFailure(name: name)
                    written = true
                }
            }
            if written {
                bumpRevisionLocked(&meta)
                saveMetaLocked(meta)
            }
        }
    }
}

/// Stage times for one display operation, for
/// the diagnostic record. No work title, URL or
/// address is ever written from here.
struct NovelDisplayStageDiagnostic {
    var operationStartedAt = Date()
    var gateWaitSeconds: TimeInterval = 0
    var communicationSeconds: TimeInterval = 0
    var saveSeconds: TimeInterval = 0
    var extractionQueueWaitSeconds: TimeInterval = 0
    var extractionSeconds: TimeInterval = 0
    var coverSeconds: TimeInterval = 0
    var timeoutSeconds: TimeInterval?

    func record(result: String) {
        func text(_ value: TimeInterval) -> String {
            String(format: "%.2f", max(0, value))
        }
        var line = "小説表示段階 結果=\(result)"
            + " 順待ち=\(text(gateWaitSeconds))秒"
            + " 通信=\(text(communicationSeconds))秒"
            + " 保存=\(text(saveSeconds))秒"
            + " 抽出順待ち="
            + "\(text(extractionQueueWaitSeconds))秒"
            + " 抽出=\(text(extractionSeconds))秒"
            + " ぐるぐる=\(text(coverSeconds))秒"
            + " 全体="
            + "\(text(Date().timeIntervalSince(operationStartedAt)))秒"
        if let timeoutSeconds {
            line += " 通信制限=\(text(timeoutSeconds))秒"
        }
        PageDiagnostic.record(line)
    }
}

/// The one serial extraction queue. Fetching and
/// extraction are separate: a fetched page is
/// saved (or, for an update check, staged) and
/// queued here, the site slot is released, and
/// this queue extracts one episode at a time.
/// Stopping an update never cancels a job here.
@MainActor
final class NovelExtractionQueue {
    static let shared = NovelExtractionQueue()
    static let failureNotification = Notification.Name(
        "pocketLink.novelExtractionFailed")

    private let owner = UUID().uuidString
    private var running = false
    private var waiters:
        [UUID: [CheckedContinuation<
            NovelExtractionResult, Never>]] = [:]
    private var enqueuedAt: [UUID: Date] = [:]
    /// Results of recently finished jobs, so a
    /// waiter that registers just after its job
    /// finished still gets that job's result
    /// instead of waiting for a finish that
    /// already happened.
    private var recentResults:
        [UUID: NovelExtractionResult] = [:]
    private var recentResultOrder: [UUID] = []
    private var jobsChangedObserver: NSObjectProtocol?

    private init() {
        jobsChangedObserver = NotificationCenter
            .default.addObserver(
                forName: NovelExtractionQueueStore
                    .jobsChangedNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.resumeWaitersForRemovedJobs()
                    // A restore may have replaced the
                    // queue with new jobs.
                    self?.start()
                }
            }
    }

    /// Starts or resumes the queue. Called when
    /// the app opens and when a background update
    /// runs; only fetched-but-unfinished jobs are
    /// in the store, so nothing else is scanned.
    func start() {
        guard !running else { return }
        running = true
        Task { @MainActor [weak self] in
            await self?.runLoop()
            self?.running = false
            // A job queued in the gap between the
            // loop ending and this flag clearing
            // starts the queue again.
            if NovelExtractionQueueStore
                .hasRunnableOrClaimedWork(
                    owner: self?.owner ?? "") {
                self?.start()
            }
        }
    }

    /// `token` is the clear generation captured
    /// when the caller's operation began (the
    /// fetch that saved the page); it is carried
    /// in the job, never captured fresh at
    /// extraction time. A caller whose operation
    /// is the extraction itself (display, manual)
    /// passes none and the generation is captured
    /// as the job is queued.
    @discardableResult
    func enqueueSavedPage(
        item: LinkItem, pageURL: URL,
        priority: NovelExtractionPriority,
        forceRetry: Bool,
        archiveFingerprint:
            PageArchiveStore.ContentFingerprint? = nil,
        itemOverride: LinkItem? = nil,
        token: PageArchiveStore.SaveToken? = nil
    ) -> NovelExtractionJob {
        let token = token ?? PageArchiveStore.saveToken()
        let job = NovelExtractionQueueStore.enqueue(
            NovelExtractionJob(
                id: UUID(), kind: .savedPage,
                priority: priority, sequence: 0,
                createdAt: Date(), siteID: item.id,
                siteTitle: item.title,
                registeredURLString: item.urlString,
                pageURLString: pageURL.absoluteString,
                normalizedURL:
                    PageArchiveStore.normalizedURLKey(
                        pageURL),
                itemOverride: itemOverride,
                archiveFingerprint: archiveFingerprint,
                forceRetry: forceRetry,
                clearGeneration: PageArchiveStore
                    .capturedGeneration(of: token)))
        if enqueuedAt[job.id] == nil {
            enqueuedAt[job.id] = Date()
        }
        start()
        return job
    }

    /// Display extraction: joins a queued or
    /// running job for the episode, and does not
    /// retry a recorded failure while the
    /// settings are unchanged.
    func extractForDisplay(
        item: LinkItem, pageURL: URL
    ) async -> NovelExtractionResult {
        let token = PageArchiveStore.saveToken()
        if let existing = NovelExtractionQueueStore
            .job(kind: .savedPage, siteID: item.id,
                 normalizedURL: PageArchiveStore
                     .normalizedURLKey(pageURL)) {
            // The displayed episode goes first.
            // Joining the queued job: its own
            // generation stands (the operation that
            // fetched the page), not this display's.
            let upgraded = enqueueSavedPage(
                item: item, pageURL: pageURL,
                priority: .high, forceRetry: false,
                archiveFingerprint:
                    existing.archiveFingerprint,
                itemOverride: existing.itemOverride,
                token: existing.saveToken ?? token)
            return await wait(for: upgraded)
        }
        if let failure = NovelExtractionQueueStore
            .failure(siteID: item.id, pageURL: pageURL),
           failure.signature
               == NovelExtractionSettingsSignature
                   .current(pageURL: pageURL) {
            return NovelExtractionResult(
                outcome: .failed,
                signature: failure.signature)
        }
        let job = enqueueSavedPage(
            item: item, pageURL: pageURL,
            priority: .high, forceRetry: false,
            token: token)
        return await wait(for: job)
    }

    /// Manual 「テキスト抽出」: always retries,
    /// at the front of the queue.
    func extractManually(
        item: LinkItem, pageURL: URL
    ) async -> NovelExtractionResult {
        let job = enqueueSavedPage(
            item: item, pageURL: pageURL,
            priority: .high, forceRetry: true,
            token: PageArchiveStore.saveToken())
        return await wait(for: job)
    }

    func wait(
        for job: NovelExtractionJob
    ) async -> NovelExtractionResult {
        if let result = recentResults[job.id] {
            return result
        }
        if NovelExtractionQueueStore
            .isDisabledUnreadable(jobID: job.id) {
            return NovelExtractionResult(
                outcome: .failed)
        }
        // Deleted (or finished in another process)
        // before this waiter registered: answer
        // now instead of under a cover forever.
        guard NovelExtractionQueueStore
            .contains(jobID: job.id)
        else {
            return NovelExtractionResult(
                outcome: .superseded)
        }
        start()
        return await withCheckedContinuation {
            continuation in
            if let result = recentResults[job.id] {
                continuation.resume(returning: result)
                return
            }
            waiters[job.id, default: []]
                .append(continuation)
        }
    }

    /// Waits for a job, but a cancelled waiter
    /// (an update stopped by hand, a background
    /// run out of time) stops waiting while the
    /// job itself continues and still reflects
    /// its result when it finishes.
    func waitUnlessCancelled(
        for job: NovelExtractionJob
    ) async -> NovelExtractionResult? {
        await waitUnlessCancelled(jobID: job.id)
    }

    func waitUnlessCancelled(
        jobID: UUID
    ) async -> NovelExtractionResult? {
        if let result = recentResults[jobID] {
            return result
        }
        if NovelExtractionQueueStore
            .isDisabledUnreadable(jobID: jobID) {
            return NovelExtractionResult(
                outcome: .failed)
        }
        guard NovelExtractionQueueStore
            .contains(jobID: jobID)
        else {
            return NovelExtractionResult(
                outcome: .superseded)
        }
        start()
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation {
                (continuation:
                    CheckedContinuation<
                        NovelExtractionResult?, Never>) in
                if let result = recentResults[jobID] {
                    continuation.resume(
                        returning: result)
                    return
                }
                cancellableWaiters[waiterID] =
                    (jobID: jobID,
                     continuation: continuation)
                if Task.isCancelled {
                    resumeCancellableWaiter(
                        waiterID, result: nil)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.resumeCancellableWaiter(
                    waiterID, result: nil)
            }
        }
    }

    private var cancellableWaiters:
        [UUID: (jobID: UUID,
                continuation: CheckedContinuation<
                    NovelExtractionResult?, Never>)] = [:]

    private func resumeCancellableWaiter(
        _ waiterID: UUID,
        result: NovelExtractionResult?
    ) {
        guard let waiter =
            cancellableWaiters.removeValue(
                forKey: waiterID)
        else { return }
        waiter.continuation.resume(returning: result)
    }

    private func runLoop() async {
        while true {
            let leaseSeconds = TimeInterval(
                TimeoutSettingsStore
                    .parameters(for: .screen)
                    .domainLeaseSeconds)
            guard let job = NovelExtractionQueueStore
                .claimNext(
                    owner: owner,
                    leaseSeconds: leaseSeconds)
            else {
                // Release waiters of jobs disabled
                // as unreadable during the claim
                // scan before deciding to wait.
                resumeWaitersForRemovedJobs()
                if NovelExtractionQueueStore
                    .hasRunnableOrClaimedWork(
                        owner: owner) {
                    // Another process is extracting;
                    // wait for its claim to end or
                    // expire, then take the next job.
                    try? await Task.sleep(
                        for: .milliseconds(200))
                    continue
                }
                return
            }
            let queuedAt = enqueuedAt[job.id]
                ?? job.createdAt
            let startedAt = Date()
            let claimOwner = owner
            let heartbeat = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(
                        for: .seconds(
                            max(1, leaseSeconds / 2)))
                    NovelExtractionQueueStore
                        .renewClaim(
                            owner: claimOwner,
                            jobID: job.id,
                            leaseSeconds: leaseSeconds)
                }
            }
            MainStallDiagnostic.note("抽出")
            var result = await process(job)
            heartbeat.cancel()
            result.queueWaitSeconds = max(
                0, startedAt.timeIntervalSince(queuedAt))
            result.extractionSeconds = max(
                0, Date().timeIntervalSince(startedAt))
            enqueuedAt[job.id] = nil
            recentResults[job.id] = result
            recentResultOrder.append(job.id)
            if recentResultOrder.count > 100 {
                let dropped = recentResultOrder
                    .removeFirst()
                recentResults[dropped] = nil
            }
            NovelExtractionQueueStore.finish(
                job: job, result: result)
            if result.outcome == .failed
                || result.signature != nil {
                NotificationCenter.default.post(
                    name: Self.failureNotification,
                    object: nil,
                    userInfo: [
                        "siteID": job.siteID,
                        "pageURLString":
                            job.pageURLString,
                    ])
            }
            // Contents records and update judgements
            // are database writes, not saved-page
            // files; refresh the same derived state
            // a saved-page change refreshes, without
            // replacing anything being read.
            if result.outcome == .contentsRecorded
                || result.outcome == .updateFresh
                || result.outcome == .updateCache
                || result.outcome == .failed
                || result.signature != nil {
                if let item = NovelStore.shared
                    .registration(for: job.siteID) {
                    NovelStore.shared
                        .noteSavedPagesChanged(for: item)
                }
            }
            for continuation in
                waiters.removeValue(forKey: job.id)
                    ?? [] {
                continuation.resume(returning: result)
            }
            for (waiterID, waiter) in
                cancellableWaiters
            where waiter.jobID == job.id {
                resumeCancellableWaiter(
                    waiterID, result: result)
            }
            resumeWaitersForRemovedJobs(
                finishedJobID: job.id)
        }
    }

    /// A job deleted with its page or site while
    /// someone waited on it never finishes; its
    /// waiters are answered as superseded instead
    /// of waiting under a cover forever.
    private func resumeWaitersForRemovedJobs(
        finishedJobID: UUID? = nil
    ) {
        // Only the jobs someone here is waiting
        // on or timing are checked, against the
        // in-memory list; this runs after every
        // finished job, so it must not build
        // the whole present set. The pending
        // update judgements are the exception:
        // their cleanup takes the present set,
        // so it runs only when an update-check
        // job was actually removed since the
        // last check (a finished one clears its
        // own judgement in
        // `completeQueuedUpdateCheck`).
        var candidates = Set(waiters.keys)
        candidates.formUnion(
            cancellableWaiters.values.map(\.jobID))
        candidates.formUnion(enqueuedAt.keys)
        let missing = NovelExtractionQueueStore
            .missingJobIDs(from: candidates)
        for jobID in missing {
            enqueuedAt[jobID] = nil
        }
        var removedUpdateChecks =
            NovelExtractionQueueStore
                .drainRemovedUpdateCheckJobIDs()
        // The job that just finished cleared its
        // own judgement; only removals beyond
        // it need the whole-set cleanup.
        if let finishedJobID {
            removedUpdateChecks.remove(finishedJobID)
        }
        if !removedUpdateChecks.isEmpty {
            NovelStore.shared
                .clearPendingUpdateJudgements(
                    notIn: NovelExtractionQueueStore
                        .jobIDs())
        }
        for jobID in Array(waiters.keys)
        where missing.contains(jobID) {
            let outcome: NovelExtractionOutcome =
                NovelExtractionQueueStore
                    .isDisabledUnreadable(jobID: jobID)
                ? .failed : .superseded
            for continuation in
                waiters.removeValue(forKey: jobID)
                    ?? [] {
                continuation.resume(
                    returning: NovelExtractionResult(
                        outcome: outcome))
            }
        }
        for (waiterID, waiter) in cancellableWaiters
        where missing.contains(waiter.jobID) {
            let outcome: NovelExtractionOutcome =
                NovelExtractionQueueStore
                    .isDisabledUnreadable(
                        jobID: waiter.jobID)
                ? .failed : .superseded
            resumeCancellableWaiter(
                waiterID,
                result: NovelExtractionResult(
                    outcome: outcome))
        }
    }

    private func process(
        _ job: NovelExtractionJob
    ) async -> NovelExtractionResult {
        switch job.kind {
        case .savedPage:
            return await processSavedPage(job)
        case .updateCheck:
            return await NovelStore.shared
                .completeQueuedUpdateCheck(job)
        }
    }

    private func processSavedPage(
        _ job: NovelExtractionJob
    ) async -> NovelExtractionResult {
        // A removal since the operation that
        // queued this job began discards it whole:
        // no contents recording, no text install,
        // no page-data discard for a cleared page.
        if let token = job.saveToken,
           !PageArchiveStore.isCurrent(token) {
            return NovelExtractionResult(
                outcome: .superseded)
        }
        guard let pageURL = job.pageURL else {
            return NovelExtractionResult(
                outcome: .superseded)
        }
        let item = job.itemOverride
            ?? NovelStore.shared.registration(
                for: job.siteID)
        guard let item else {
            return NovelExtractionResult(
                outcome: .superseded)
        }
        let registeredURL = job.registeredURL
            ?? item.url
        let saved = await Task.detached(
            priority: .userInitiated
        ) {
            PageArchiveStore.load(
                itemID: job.siteID,
                registeredURL: registeredURL,
                expectedURL: pageURL)
        }.value
        guard let saved else {
            // Page data already discarded after an
            // earlier extraction, or deleted: text
            // held means the purpose is met.
            let hasText = await Task.detached(
                priority: .userInitiated
            ) {
                PageArchiveStore.loadNovelText(
                    itemID: job.siteID,
                    registeredURL: registeredURL,
                    pageURL: pageURL) != nil
            }.value
            return NovelExtractionResult(
                outcome: hasText
                    ? .extracted : .noArchive)
        }
        // The HTML, the login judgement over it
        // and its fingerprint are made once,
        // off the main actor: the fingerprint
        // is the identity the install below is
        // guarded by, and the HTML and login
        // judgement are handed to the
        // preparation instead of it taking the
        // HTML out of the same archive and
        // judging login a second time. A login
        // screen is still the preparation's
        // judgement to return; nothing is
        // decided from it here. The install's
        // own identity re-check inside
        // `replaceNovelText` stays: it reads
        // the archive as it stands at install
        // time, which may have changed since.
        let judged = await Task.detached(
            priority: .userInitiated
        ) { () -> (
            html: String?,
            login: LoginPageDetector.Assessment?,
            fingerprint: PageArchiveStore
                .ContentFingerprint?
        ) in
            NovelPerformanceCounters
                .recordHTMLExtraction()
            guard let html = PageArchiveStore
                .mainResourceHTML(from: saved.data)
            else { return (nil, nil, nil) }
            return (
                html: html,
                login: NovelLinkDetector
                    .loginAssessment(
                        url: pageURL, html: html),
                fingerprint: NovelLinkDetector
                    .htmlFingerprint(html: html))
        }.value
        guard let fingerprint = judged.fingerprint
        else {
            return NovelExtractionResult(
                outcome: .failed,
                signature:
                    NovelExtractionSettingsSignature
                        .current(pageURL: pageURL))
        }
        let prepared = await NovelBodyExtractionService
            .prepare(
                itemID: job.siteID,
                registeredURL: registeredURL,
                pageURL: pageURL,
                archiveData: saved.data,
                shouldRecordContentsPage: false,
                itemOverride: job.itemOverride,
                precomputedHTMLAndLogin: (
                    html: judged.html,
                    login: judged.login),
                token: job.saveToken)
        // Deleted while preparing (site, saved
        // page, cleanup, restore): install and
        // record nothing for the deleted job.
        guard NovelExtractionQueueStore.contains(
            jobID: job.id)
        else {
            return NovelExtractionResult(
                outcome: .superseded)
        }
        switch prepared.outcome {
        case .superseded:
            return NovelExtractionResult(
                outcome: .superseded)
        case .contentsRecorded:
            if let token = job.saveToken,
               !PageArchiveStore.isCurrent(token) {
                return NovelExtractionResult(
                    outcome: .superseded)
            }
            await NovelBodyExtractionService
                .recordContentsPage(from: prepared)
            return NovelExtractionResult(
                outcome: .contentsRecorded)
        case .login:
            return NovelExtractionResult(outcome: .login)
        case .notApplicable:
            return NovelExtractionResult(
                outcome: .notApplicable)
        case .failed:
            return NovelExtractionResult(
                outcome: .failed,
                signature: prepared.signature)
        case .extracted:
            guard let record = prepared.record else {
                return NovelExtractionResult(
                    outcome: .failed,
                    signature: prepared.signature)
            }
            let linkRecord = prepared.linkRecord
            let discard = prepared.discardPageData
            let replaced = await Task.detached(
                priority: .userInitiated
            ) {
                PageArchiveStore.replaceNovelText(
                    itemID: job.siteID,
                    registeredURL: registeredURL,
                    pageURL: pageURL, record: record,
                    linkRecord: linkRecord,
                    expectedHTMLFingerprint: fingerprint,
                    discardPageData: discard,
                    token: job.saveToken)
            }.value
            if replaced {
                return NovelExtractionResult(
                    outcome: .extracted)
            }
            if let token = job.saveToken,
               !PageArchiveStore.isCurrent(token) {
                return NovelExtractionResult(
                    outcome: .superseded)
            }
            // The install or its chain, owners or
            // catalogue record failed (or the
            // archive changed under this job): not
            // an extracted success, and not an
            // extraction-settings failure either,
            // so no failure signature is recorded
            // and the next entrance retries.
            PageDiagnostic.record(
                "本文抽出 結果=記録失敗")
            return NovelExtractionResult(
                outcome: .failed)
        }
    }
}
