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
/// failure records, following the saved-page
/// pending store's shape: small on-device records
/// in UserDefaults through StoredJSON, travelling
/// in ZIP backups in the catalogue. The staged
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
    private static let key =
        "pocketLink.novelExtractionQueue.v1"
    private static let lock = NSLock()

    private static func notifyJobsChanged() {
        NotificationCenter.default.post(
            name: jobsChangedNotification,
            object: nil)
    }

    struct State: Codable {
        var jobs: [NovelExtractionJob] = []
        var failures: [NovelExtractionFailureRecord] = []
        var nextSequence: Int64 = 1
        var claimOwner: String?
        var claimJobID: UUID?
        var claimExpiresAt: Date?
    }

    /// Shared with the background process the
    /// same way the domain gate is, so a claim
    /// taken by a night run is visible in the
    /// foreground and the queue stays serial
    /// across processes.
    private static var defaults: UserDefaults {
        PhoneWidgetAppGroup.defaults ?? .standard
    }

    private static func loadLocked() -> State {
        StoredJSON.load(
            State.self, key: key, defaults: defaults)
            ?? State()
    }

    private static func saveLocked(_ state: State) {
        StoredJSON.save(state, key: key, defaults: defaults)
    }

    static func state() -> State {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    static func jobs() -> [NovelExtractionJob] {
        state().jobs.sorted {
            if $0.priority != $1.priority {
                return $0.priority < $1.priority
            }
            return $0.sequence < $1.sequence
        }
    }

    static func failures()
        -> [NovelExtractionFailureRecord] {
        state().failures
    }

    static func failure(
        siteID: UUID, pageURL: URL
    ) -> NovelExtractionFailureRecord? {
        let key = PageArchiveStore.normalizedURLKey(pageURL)
        return failures().first {
            $0.siteID == siteID && $0.normalizedURL == key
        }
    }

    /// Failure keys for one work's contents, read
    /// once for the whole contents instead of once
    /// per episode.
    static func failureKeys(
        siteIDs: Set<UUID>
    ) -> Set<String> {
        Set(failures().compactMap {
            siteIDs.contains($0.siteID)
                ? $0.normalizedURL : nil
        })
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
        var state = loadLocked()
        var job = job
        if let index = state.jobs.firstIndex(where: {
            $0.kind == job.kind
                && $0.siteID == job.siteID
                && $0.normalizedURL == job.normalizedURL
                && $0.id != state.claimJobID
        }) {
            var existing = state.jobs[index]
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
            state.jobs[index] = existing
            saveLocked(state)
            return existing
        }
        if let running = state.jobs.first(where: {
            $0.id == state.claimJobID
                && $0.kind == job.kind
                && $0.siteID == job.siteID
                && $0.normalizedURL == job.normalizedURL
        }), job.kind == .savedPage,
           !job.forceRetry,
           job.archiveFingerprint == nil
               || job.archiveFingerprint
                   == running.archiveFingerprint {
            return running
        }
        job.sequence = state.nextSequence
        state.nextSequence += 1
        state.jobs.append(job)
        saveLocked(state)
        return job
    }

    /// Claims the next job for this process. The
    /// claim is shared through the store so the
    /// foreground and a background Shortcut action
    /// do not extract in parallel; it expires on
    /// the domain-lease setting and is renewed
    /// while the job runs, so a killed process
    /// does not hold the queue forever and the
    /// fetched-but-unfinished job resumes.
    static func claimNext(
        owner: String, leaseSeconds: TimeInterval
    ) -> NovelExtractionJob? {
        lock.lock()
        defer { lock.unlock() }
        var state = loadLocked()
        let now = Date()
        if let claimOwner = state.claimOwner,
           claimOwner != owner,
           let expires = state.claimExpiresAt,
           expires > now,
           state.jobs.contains(where: {
               $0.id == state.claimJobID
           }) {
            return nil
        }
        let ordered = state.jobs.sorted {
            if $0.priority != $1.priority {
                return $0.priority < $1.priority
            }
            return $0.sequence < $1.sequence
        }
        guard let next = ordered.first else {
            state.claimOwner = nil
            state.claimJobID = nil
            state.claimExpiresAt = nil
            saveLocked(state)
            return nil
        }
        state.claimOwner = owner
        state.claimJobID = next.id
        state.claimExpiresAt =
            now.addingTimeInterval(max(1, leaseSeconds))
        saveLocked(state)
        return next
    }

    static func renewClaim(
        owner: String, jobID: UUID,
        leaseSeconds: TimeInterval
    ) {
        lock.lock()
        defer { lock.unlock() }
        var state = loadLocked()
        guard state.claimOwner == owner,
              state.claimJobID == jobID else { return }
        state.claimExpiresAt = Date()
            .addingTimeInterval(max(1, leaseSeconds))
        saveLocked(state)
    }

    static func hasClaimableWork(owner: String) -> Bool {
        let state = state()
        guard !state.jobs.isEmpty else { return false }
        if let claimOwner = state.claimOwner,
           claimOwner != owner,
           let expires = state.claimExpiresAt,
           expires > Date(),
           state.jobs.contains(where: {
               $0.id == state.claimJobID
           }) {
            return false
        }
        return true
    }

    static func contains(jobID: UUID) -> Bool {
        jobs().contains { $0.id == jobID }
    }

    static func hasJobs() -> Bool {
        !state().jobs.isEmpty
    }

    /// Removes a finished job and records or
    /// clears its failure in the same write.
    static func finish(
        job: NovelExtractionJob,
        result: NovelExtractionResult
    ) {
        lock.lock()
        defer { lock.unlock() }
        var state = loadLocked()
        state.jobs.removeAll { $0.id == job.id }
        if state.claimJobID == job.id {
            state.claimOwner = nil
            state.claimJobID = nil
            state.claimExpiresAt = nil
        }
        if let staged = job.stagedArchiveFileName {
            removeStagedArchiveLocked(staged)
        }
        switch result.outcome {
        case .extracted, .contentsRecorded,
             .updateFresh, .updateCache:
            if result.signature == nil {
                state.failures.removeAll {
                    $0.siteID == job.siteID
                        && $0.normalizedURL
                            == job.normalizedURL
                }
            } else if let signature = result.signature {
                upsertFailureLocked(
                    &state, job: job, signature: signature)
            }
        case .failed:
            if let signature = result.signature {
                upsertFailureLocked(
                    &state, job: job, signature: signature)
            }
        case .login, .notApplicable, .noArchive,
             .superseded, .updateFailed:
            break
        }
        saveLocked(state)
    }

    private static func upsertFailureLocked(
        _ state: inout State,
        job: NovelExtractionJob,
        signature: NovelExtractionSettingsSignature
    ) {
        let record = NovelExtractionFailureRecord(
            id: state.failures.first(where: {
                $0.siteID == job.siteID
                    && $0.normalizedURL
                        == job.normalizedURL
            })?.id ?? UUID(),
            siteID: job.siteID,
            siteTitle: job.siteTitle,
            registeredURLString:
                job.registeredURLString,
            pageURLString: job.pageURLString,
            normalizedURL: job.normalizedURL,
            signature: signature,
            failedAt: Date())
        state.failures.removeAll {
            $0.siteID == job.siteID
                && $0.normalizedURL == job.normalizedURL
        }
        state.failures.append(record)
    }

    static func removeForSites(_ siteIDs: Set<UUID>) {
        guard !siteIDs.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var state = loadLocked()
        for job in state.jobs
        where siteIDs.contains(job.siteID) {
            if let staged = job.stagedArchiveFileName {
                removeStagedArchiveLocked(staged)
            }
        }
        state.jobs.removeAll {
            siteIDs.contains($0.siteID)
        }
        state.failures.removeAll {
            siteIDs.contains($0.siteID)
        }
        if let claimJobID = state.claimJobID,
           !state.jobs.contains(where: {
               $0.id == claimJobID
           }) {
            state.claimOwner = nil
            state.claimJobID = nil
            state.claimExpiresAt = nil
        }
        saveLocked(state)
        notifyJobsChanged()
    }

    static func cancelAll() {
        lock.lock()
        defer { lock.unlock() }
        var state = loadLocked()
        for job in state.jobs {
            if let staged = job.stagedArchiveFileName {
                removeStagedArchiveLocked(staged)
            }
        }
        state.jobs = []
        state.failures = []
        state.claimOwner = nil
        state.claimJobID = nil
        state.claimExpiresAt = nil
        saveLocked(state)
        notifyJobsChanged()
    }

    static func cancelExcept(siteIDs kept: Set<UUID>) {
        lock.lock()
        defer { lock.unlock() }
        var state = loadLocked()
        for job in state.jobs
        where !kept.contains(job.siteID) {
            if let staged = job.stagedArchiveFileName {
                removeStagedArchiveLocked(staged)
            }
        }
        state.jobs.removeAll { !kept.contains($0.siteID) }
        state.failures.removeAll {
            !kept.contains($0.siteID)
        }
        if let claimJobID = state.claimJobID,
           !state.jobs.contains(where: {
               $0.id == claimJobID
           }) {
            state.claimOwner = nil
            state.claimJobID = nil
            state.claimExpiresAt = nil
        }
        saveLocked(state)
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
        let keys = Set(pageURLs.map {
            PageArchiveStore.normalizedURLKey($0)
        })
        lock.lock()
        defer { lock.unlock() }
        var state = loadLocked()
        for job in state.jobs
        where siteIDs.contains(job.siteID)
            && keys.contains(job.normalizedURL) {
            if let staged = job.stagedArchiveFileName {
                removeStagedArchiveLocked(staged)
            }
        }
        state.jobs.removeAll {
            siteIDs.contains($0.siteID)
                && keys.contains($0.normalizedURL)
        }
        state.failures.removeAll {
            siteIDs.contains($0.siteID)
                && keys.contains($0.normalizedURL)
        }
        if let claimJobID = state.claimJobID,
           !state.jobs.contains(where: {
               $0.id == claimJobID
           }) {
            state.claimOwner = nil
            state.claimJobID = nil
            state.claimExpiresAt = nil
        }
        saveLocked(state)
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
        var state = loadLocked()
        if let restoredJobs {
            for job in state.jobs {
                if let staged =
                    job.stagedArchiveFileName {
                    removeStagedArchiveLocked(staged)
                }
            }
            state.jobs = self.restoredJobs(
                restoredJobs, sites: sites,
                keepUnmappedSiteID: true,
                startingSequence: state.nextSequence)
            state.nextSequence +=
                Int64(state.jobs.count) + 1
            state.claimOwner = nil
            state.claimJobID = nil
            state.claimExpiresAt = nil
        }
        if let restoredFailures {
            state.failures = self.restoredFailures(
                restoredFailures, sites: sites,
                keepUnmappedSiteID: true)
        }
        saveLocked(state)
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
        var state = loadLocked()
        if let restoredJobs {
            let currentKeys = Set(state.jobs.map {
                $0.siteID.uuidString + "|"
                    + $0.normalizedURL
            })
            let additions = self.restoredJobs(
                restoredJobs, sites: sites,
                keepUnmappedSiteID: false,
                startingSequence: state.nextSequence)
                .filter {
                    !currentKeys.contains(
                        $0.siteID.uuidString + "|"
                            + $0.normalizedURL)
                }
            state.jobs.append(contentsOf: additions)
            state.nextSequence +=
                Int64(additions.count) + 1
        }
        if let restoredFailures {
            let currentKeys = Set(state.failures.map {
                $0.siteID.uuidString + "|"
                    + $0.normalizedURL
            })
            state.failures.append(contentsOf:
                self.restoredFailures(
                    restoredFailures, sites: sites,
                    keepUnmappedSiteID: false)
                    .filter {
                        !currentKeys.contains(
                            $0.siteID.uuidString + "|"
                                + $0.normalizedURL)
                    })
        }
        saveLocked(state)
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
            if NovelExtractionQueueStore.hasJobs() {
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
            .jobs().first(where: {
                $0.kind == .savedPage
                    && $0.siteID == item.id
                    && $0.normalizedURL
                        == PageArchiveStore
                            .normalizedURLKey(pageURL)
            }) {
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
        // Deleted (or finished in another process)
        // before this waiter registered: answer
        // now instead of under a cover forever.
        guard NovelExtractionQueueStore.jobs()
            .contains(where: { $0.id == job.id })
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
        guard NovelExtractionQueueStore.jobs()
            .contains(where: { $0.id == jobID })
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
                if NovelExtractionQueueStore.hasJobs() {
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
            resumeWaitersForRemovedJobs()
        }
    }

    /// A job deleted with its page or site while
    /// someone waited on it never finishes; its
    /// waiters are answered as superseded instead
    /// of waiting under a cover forever.
    private func resumeWaitersForRemovedJobs() {
        let present = Set(
            NovelExtractionQueueStore.jobs().map(\.id))
        enqueuedAt = enqueuedAt.filter {
            present.contains($0.key)
        }
        NovelStore.shared
            .clearPendingUpdateJudgements(
                notIn: present)
        for jobID in Array(waiters.keys)
        where !present.contains(jobID) {
            for continuation in
                waiters.removeValue(forKey: jobID)
                    ?? [] {
                continuation.resume(
                    returning: NovelExtractionResult(
                        outcome: .superseded))
            }
        }
        for (waiterID, waiter) in cancellableWaiters
        where !present.contains(waiter.jobID) {
            resumeCancellableWaiter(
                waiterID,
                result: NovelExtractionResult(
                    outcome: .superseded))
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
        guard let fingerprint = PageArchiveStore
            .htmlFingerprint(archiveData: saved.data)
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
