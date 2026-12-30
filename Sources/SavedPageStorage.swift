import Foundation
import WebKit

/// Keeps a copy of each origin's site records in the app's own
/// storage and hands them back to the page when it is shown:
/// localStorage, sessionStorage, IndexedDB and the cookies
/// visible to the page (`document.cookie`; HttpOnly cookies
/// are not reachable from a page and stay in the browser's
/// cookie store, which the archive load shares).
///
/// Why: a page shown from its saved web archive does not reliably
/// share the live site's storage containers, so records a site
/// keeps there (study-site history and the like) were invisible on
/// the saved page and edits made there did not survive. The bridge
/// seeds the held entries before the page's own scripts run
/// (merging with whatever is already there, so neither side loses
/// records) and captures every later write back into the app's
/// copy. The same seeding/capture runs on the live page, so the
/// held copy stays in step with the online records and the two
/// sides cannot erase each other. The script runs in every frame;
/// a frame whose origin matches the seeded origin (same-origin
/// embedded frames included) is bridged, and
/// `userScriptsForAllHeldOrigins()` covers frames of other held
/// origins when the caller installs those too.
///
/// IndexedDB seeding starts at document start but cannot block
/// the page's own opens, so a page that reads IndexedDB in its
/// first script may still race the restore; the records are in
/// place for later reads and for the next load. Values that
/// cannot be represented (functions and the like) make the
/// IndexedDB part of a capture be refused rather than held
/// half-way, and the refusal is reported like an oversize one.
///
/// Limits are unchanged from the localStorage-only bridge: one
/// value at most 4 MB, everything held for one origin at most
/// 8 MB. What does not fit is not held, the rest still is, and
/// the caller is told through `CaptureResult` and
/// `captureRejectedNotification` so it can show that.
enum SavedPageStorageStore {
    struct HeldCookie: Codable, Equatable {
        var name: String
        var value: String
        /// The path `document.cookie` cannot report; held
        /// cookies are seeded back at the root path.
        var path: String = "/"
        var expiresAt: Date? = nil
    }

    struct Snapshot: Codable {
        var origin: String
        var entries: [String: String]
        /// Bumped on every capture; a page reports the version it
        /// was seeded with so a capture from a stale page merges
        /// instead of replacing newer entries.
        var version: Int
        var updatedAt: Date
        var sessionEntries: [String: String]? = nil
        var cookies: [HeldCookie]? = nil
        /// The IndexedDB dump as one JSON string (databases,
        /// stores, records with type-tagged values).
        var indexedDBJSON: String? = nil
        /// Clear generation this snapshot belongs to.
        var epoch: Int? = nil
    }

    /// Everything held for one origin, for backup / restore.
    struct HeldOriginData: Codable, Equatable {
        var origin: String
        var localEntries: [String: String]
        var sessionEntries: [String: String] = [:]
        var cookies: [HeldCookie] = []
        var indexedDBJSON: String? = nil
    }

    /// One capture from a page. A nil part means "unchanged,
    /// keep what is held" (the bridge omits parts that did
    /// not change); an empty part means the page really has
    /// none now.
    struct Capture {
        var origin: String
        var localEntries: [String: String]?
        var sessionEntries: [String: String]? = nil
        var cookies: [HeldCookie]? = nil
        var indexedDBJSON: String? = nil
        /// Why the IndexedDB part could not be captured
        /// ("tooLarge" / "unsupported" / "unavailable"),
        /// when the bridge knows.
        var indexedDBRejection: String? = nil
        var deletedLocalKeys: [String] = []
        var deletedSessionKeys: [String] = []
        var seedVersion: Int = 0
        /// Clear generation the page was seeded in; a capture
        /// from before a clear is refused whole, so clearing
        /// site records cannot be undone by a page that was
        /// still open. Nil only from an older payload.
        var epoch: Int? = nil
    }

    struct CaptureResult: Equatable {
        /// Whether anything was written.
        var stored: Bool
        /// Kinds that could not be held ("localStorage",
        /// "sessionStorage", "cookies", "indexedDB"),
        /// because of the size limits or an unrepresentable
        /// IndexedDB value. The rest was held.
        var rejectedKinds: [String]
        /// The capture came from before a clear and was
        /// refused whole.
        var staleEpoch: Bool
        /// Held version after the capture.
        var version: Int
    }

    /// Posted when part of a capture could not be held.
    /// User info: "origin" (String), "kinds" ([String]).
    /// Display is the caller's; this is only the signal.
    static let captureRejectedNotification = Notification.Name(
        "pocketLink.savedPageStorageCaptureRejected")

    private static let lock = NSLock()
    /// localStorage itself is capped near 5 MB per origin; refuse
    /// anything far beyond that so a hostile page cannot fill the
    /// app's storage through the bridge.
    private static let maxTotalBytes = 8 * 1024 * 1024
    private static let maxValueBytes = 4 * 1024 * 1024
    /// Bumped by `removeAll()`; see `Capture.epoch`.
    private static var epoch = 0

    static func origin(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased() else { return nil }
        if let port = url.port {
            let isDefault = (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
            if !isDefault { return "\(scheme)://\(host):\(port)" }
        }
        return "\(scheme)://\(host)"
    }

    /// Where the held copies live. Not private: the
    /// storage breakdown and the 「サイトの記録と
    /// ログイン」 size count the bridge through this
    /// one definition, so the counted folder can
    /// never drift from the folder `removeAll()`
    /// deletes.
    static var directory: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("SavedPageStorage", isDirectory: true)
    }

    private static func fileURL(forOrigin origin: String) -> URL? {
        // FNV-1a over the origin; the snapshot itself records the
        // exact origin and load() verifies it.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in origin.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        let name = String(hash, radix: 16) + "-" + String(origin.utf8.count) + ".json"
        return directory?.appendingPathComponent(name)
    }

    static func load(origin: String) -> Snapshot? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked(origin: origin)
    }

    private static func loadLocked(origin: String) -> Snapshot? {
        guard let fileURL = fileURL(forOrigin: origin),
              let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.origin == origin else { return nil }
        return snapshot
    }

    private static func allSnapshotsLocked() -> [Snapshot] {
        guard let directory = Self.directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { file in
            guard file.pathExtension == "json",
                  let data = try? Data(contentsOf: file),
                  let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data)
            else { return nil }
            return snapshot
        }
    }

    /// The current clear generation, for seeding a page
    /// that has no held snapshot yet.
    static func currentEpoch() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return epoch
    }

    static func heldOrigins() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return allSnapshotsLocked().map(\.origin).sorted()
    }

    /// Origin and last-update time of one held file, for
    /// the storage breakdown. Decodes only those two
    /// fields instead of the whole snapshot, and returns
    /// nil for a file that is not a readable snapshot so
    /// the caller can still count its bytes.
    struct HeldFileSummary: Equatable {
        var origin: String
        var updatedAt: Date
    }

    static func heldFileSummary(
        at fileURL: URL
    ) -> HeldFileSummary? {
        struct Fields: Decodable {
            var origin: String
            var updatedAt: Date
        }
        guard fileURL.pathExtension == "json",
              let data = try? Data(contentsOf: fileURL),
              let fields = try? JSONDecoder().decode(
                  Fields.self, from: data)
        else { return nil }
        return HeldFileSummary(
            origin: fields.origin,
            updatedAt: fields.updatedAt)
    }

    /// Records a capture from a page.
    ///
    /// When the page was seeded with the current version, its
    /// snapshot already contains everything held, so it replaces
    /// the held copy and deletions/reset work as the site
    /// intends. When another page has captured since (stale
    /// seed), values are union-merged instead so concurrent
    /// edits cannot erase each other, and a stale page's
    /// deletions and cookie/IndexedDB removals are not honoured
    /// over newer held data.
    @discardableResult
    static func capture(_ capture: Capture) -> CaptureResult {
        lock.lock()
        let existing = loadLocked(origin: capture.origin)
        if let captureEpoch = capture.epoch,
           captureEpoch < epoch {
            let version = existing?.version ?? 0
            lock.unlock()
            return CaptureResult(
                stored: false, rejectedKinds: [],
                staleEpoch: true, version: version)
        }
        // A snapshot written in an earlier session can carry
        // a higher generation than this session has seen;
        // keep the counter monotonic so a later clear still
        // outranks pages seeded from it.
        if let captureEpoch = capture.epoch {
            epoch = max(epoch, captureEpoch)
        }
        let stale = existing != nil
            && existing!.version != capture.seedVersion
        var rejected: [String] = []

        func filteredEntries(
            _ entries: [String: String], kind: String
        ) -> [String: String] {
            let kept = entries.filter {
                $0.value.utf8.count <= maxValueBytes
            }
            if kept.count != entries.count {
                rejected.append(kind)
            }
            return kept
        }
        func mergedEntries(
            held: [String: String],
            incoming: [String: String]?,
            kind: String
        ) -> [String: String] {
            guard let incoming else { return held }
            let filtered = filteredEntries(incoming, kind: kind)
            guard stale else { return filtered }
            var merged = held
            for (key, value) in filtered {
                if let heldValue = merged[key],
                   heldValue != value {
                    merged[key] = mergedValue(
                        held: heldValue, incoming: value)
                } else {
                    merged[key] = value
                }
            }
            return merged
        }

        var local = mergedEntries(
            held: existing?.entries ?? [:],
            incoming: capture.localEntries,
            kind: "localStorage")
        var session = mergedEntries(
            held: existing?.sessionEntries ?? [:],
            incoming: capture.sessionEntries,
            kind: "sessionStorage")

        var cookies = existing?.cookies ?? []
        if let incoming = capture.cookies {
            let now = Date()
            let usable = incoming.filter { cookie in
                cookie.value.utf8.count <= maxValueBytes
                    && (cookie.expiresAt.map { $0 > now } ?? true)
            }
            if usable.count != incoming.count,
               incoming.contains(where: {
                   $0.value.utf8.count > maxValueBytes
               }) {
                rejected.append("cookies")
            }
            if stale {
                var byKey = Dictionary(
                    cookies.map {
                        ($0.name + "|" + $0.path, $0)
                    },
                    uniquingKeysWith: { first, _ in first })
                for cookie in usable
                where byKey[cookie.name + "|" + cookie.path]
                    == nil {
                    byKey[cookie.name + "|" + cookie.path]
                        = cookie
                }
                cookies = byKey.values.sorted {
                    $0.name < $1.name
                }
            } else {
                cookies = usable
            }
        }

        var indexedDB = existing?.indexedDBJSON
        if capture.indexedDBRejection != nil {
            rejected.append("indexedDB")
        } else if let incoming = capture.indexedDBJSON {
            if incoming.utf8.count > maxTotalBytes
                || largestIndexedDBRecordBytes(incoming)
                    > maxValueBytes {
                rejected.append("indexedDB")
            } else if stale, let held = indexedDB {
                indexedDB = mergedIndexedDBJSON(
                    held: held, incoming: incoming) ?? held
            } else {
                indexedDB = incoming
            }
        }

        // The 8 MB total is for everything held together.
        // Parts give way in order of how replaceable they
        // are, keeping the previously held copy of a part
        // that does not fit instead of dropping it.
        func totalBytes() -> Int {
            local.values.reduce(0) { $0 + $1.utf8.count }
                + session.values.reduce(0) { $0 + $1.utf8.count }
                + cookies.reduce(0) {
                    $0 + $1.name.utf8.count
                        + $1.value.utf8.count
                }
                + (indexedDB?.utf8.count ?? 0)
        }
        if totalBytes() > maxTotalBytes,
           indexedDB != existing?.indexedDBJSON {
            indexedDB = existing?.indexedDBJSON
            if !rejected.contains("indexedDB") {
                rejected.append("indexedDB")
            }
        }
        if totalBytes() > maxTotalBytes,
           cookies != (existing?.cookies ?? []) {
            cookies = existing?.cookies ?? []
            if !rejected.contains("cookies") {
                rejected.append("cookies")
            }
        }
        if totalBytes() > maxTotalBytes,
           session != (existing?.sessionEntries ?? [:]) {
            session = existing?.sessionEntries ?? [:]
            if !rejected.contains("sessionStorage") {
                rejected.append("sessionStorage")
            }
        }
        if totalBytes() > maxTotalBytes {
            // Even the previously held copy does not fit
            // beside the new local entries: the local part
            // of this capture is refused whole rather than
            // held half-way.
            local = existing?.entries ?? [:]
            if capture.localEntries != nil,
               !rejected.contains("localStorage") {
                rejected.append("localStorage")
            }
        }

        let unchanged = local == (existing?.entries ?? [:])
            && session == (existing?.sessionEntries ?? [:])
            && cookies == (existing?.cookies ?? [])
            && indexedDB == existing?.indexedDBJSON
        let result: CaptureResult
        if unchanged {
            result = CaptureResult(
                stored: false, rejectedKinds: rejected,
                staleEpoch: false,
                version: existing?.version ?? 0)
        } else {
            let snapshot = Snapshot(
                origin: capture.origin,
                entries: local,
                version: (existing?.version ?? 0) + 1,
                updatedAt: Date(),
                sessionEntries: session.isEmpty ? nil : session,
                cookies: cookies.isEmpty ? nil : cookies,
                indexedDBJSON: indexedDB,
                epoch: epoch)
            var stored = false
            if let fileURL = fileURL(forOrigin: capture.origin),
               let directory = Self.directory,
               let data = try? JSONEncoder().encode(snapshot) {
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                stored = (try? data.write(
                    to: fileURL, options: .atomic)) != nil
            }
            result = CaptureResult(
                stored: stored, rejectedKinds: rejected,
                staleEpoch: false, version: snapshot.version)
        }
        lock.unlock()
        if !rejected.isEmpty {
            NotificationCenter.default.post(
                name: captureRejectedNotification,
                object: nil,
                userInfo: [
                    "origin": capture.origin,
                    "kinds": rejected,
                ])
        }
        return result
    }

    /// The localStorage-only capture, as before.
    static func capture(origin: String, entries: [String: String], deletedKeys: [String], seedVersion: Int) {
        capture(Capture(
            origin: origin, localEntries: entries,
            deletedLocalKeys: deletedKeys,
            seedVersion: seedVersion))
    }

    /// Largest single record in an IndexedDB dump, in
    /// encoded bytes, for the one-value limit.
    private static func largestIndexedDBRecordBytes(
        _ json: String
    ) -> Int {
        guard let root = try? JSONSerialization.jsonObject(
            with: Data(json.utf8)) as? [String: Any],
            let databases = root["databases"] as? [Any]
        else { return json.utf8.count }
        var largest = 0
        for case let database as [String: Any] in databases {
            for case let store as [String: Any]
                in database["stores"] as? [Any] ?? [] {
                for record in store["records"] as? [Any] ?? [] {
                    if let data = try? JSONSerialization.data(
                        withJSONObject: record) {
                        largest = max(largest, data.count)
                    }
                }
            }
        }
        return largest
    }

    /// Union-merges two IndexedDB dumps record by record;
    /// the held record wins a conflict, because a stale
    /// page must not overwrite a newer capture. Nil when
    /// either dump cannot be read.
    private static func mergedIndexedDBJSON(
        held: String, incoming: String
    ) -> String? {
        func databases(
            _ json: String
        ) -> [[String: Any]]? {
            guard let root = try? JSONSerialization
                .jsonObject(with: Data(json.utf8))
                    as? [String: Any],
                let databases = root["databases"]
                    as? [[String: Any]]
            else { return nil }
            return databases
        }
        guard let heldDatabases = databases(held),
              let incomingDatabases = databases(incoming)
        else { return nil }
        func identity(_ value: Any) -> String {
            if let data = try? JSONSerialization.data(
                withJSONObject: [value]),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
            return String(describing: value)
        }
        var result = heldDatabases
        for incomingDatabase in incomingDatabases {
            guard let name = incomingDatabase["name"] as? String
            else { continue }
            guard let index = result.firstIndex(where: {
                $0["name"] as? String == name
            }) else {
                result.append(incomingDatabase)
                continue
            }
            var database = result[index]
            var stores = database["stores"]
                as? [[String: Any]] ?? []
            for incomingStore in incomingDatabase["stores"]
                as? [[String: Any]] ?? [] {
                guard let storeName = incomingStore["name"]
                    as? String else { continue }
                guard let storeIndex = stores.firstIndex(
                    where: {
                        $0["name"] as? String == storeName
                    }) else {
                    stores.append(incomingStore)
                    continue
                }
                var store = stores[storeIndex]
                var records = store["records"]
                    as? [[String: Any]] ?? []
                var seen = Set(records.map {
                    identity($0["key"] ?? NSNull())
                })
                for record in incomingStore["records"]
                    as? [[String: Any]] ?? [] {
                    let key = identity(
                        record["key"] ?? NSNull())
                    if !seen.contains(key) {
                        seen.insert(key)
                        records.append(record)
                    }
                }
                store["records"] = records
                stores[storeIndex] = store
            }
            database["stores"] = stores
            result[index] = database
        }
        guard let data = try? JSONSerialization.data(
            withJSONObject: ["databases": result]),
            let text = String(data: data, encoding: .utf8)
        else { return nil }
        return text
    }

    /// Union-merges two localStorage values. JSON objects merge key
    /// by key and JSON arrays union their elements, which is how
    /// record stores (records keyed by id, attempts as arrays) keep
    /// both sides' entries. Anything else prefers the incoming
    /// (most recently written) value.
    static func mergedValue(held: String, incoming: String) -> String {
        guard let heldObject = try? JSONSerialization.jsonObject(with: Data(held.utf8)),
              let incomingObject = try? JSONSerialization.jsonObject(with: Data(incoming.utf8)),
              let merged = mergedJSON(heldObject, incomingObject),
              let data = try? JSONSerialization.data(withJSONObject: merged),
              let text = String(data: data, encoding: .utf8) else {
            return incoming
        }
        return text
    }

    private static func mergedJSON(_ held: Any, _ incoming: Any) -> Any? {
        if let heldDict = held as? [String: Any], let incomingDict = incoming as? [String: Any] {
            var result = heldDict
            for (key, value) in incomingDict {
                if let existing = result[key] {
                    result[key] = mergedJSON(existing, value) ?? value
                } else {
                    result[key] = value
                }
            }
            return result
        }
        if let heldArray = held as? [Any], let incomingArray = incoming as? [Any] {
            var result = heldArray
            var seen = Set(heldArray.map { jsonIdentity($0) })
            for element in incomingArray {
                let identity = jsonIdentity(element)
                if !seen.contains(identity) {
                    seen.insert(identity)
                    result.append(element)
                }
            }
            return result
        }
        return incoming
    }

    private static func jsonIdentity(_ value: Any) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [value]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return String(describing: value)
    }

    // MARK: - Backup / restore

    /// All held localStorage entries by origin, for the
    /// combined backup so site records survive a device
    /// change too.
    static func exportAll() -> [String: [String: String]] {
        lock.lock()
        defer { lock.unlock() }
        var result: [String: [String: String]] = [:]
        for snapshot in allSnapshotsLocked()
        where !snapshot.entries.isEmpty {
            result[snapshot.origin] = snapshot.entries
        }
        return result
    }

    /// Everything held, all kinds, for a backup that
    /// carries the extended records too.
    static func exportAllExtended() -> [HeldOriginData] {
        lock.lock()
        defer { lock.unlock() }
        return allSnapshotsLocked().map { snapshot in
            HeldOriginData(
                origin: snapshot.origin,
                localEntries: snapshot.entries,
                sessionEntries: snapshot.sessionEntries ?? [:],
                cookies: snapshot.cookies ?? [],
                indexedDBJSON: snapshot.indexedDBJSON)
        }.sorted { $0.origin < $1.origin }
    }

    /// How a backup's held entries meet the current ones,
    /// following the records choice on the restore screen.
    enum ImportMode {
        /// 今ある記録を残す: current entries stay, only
        /// origins / keys not held yet are added.
        case addMissingOnly
        /// 上書き / 置換: the held set becomes the
        /// backup's, empty included.
        case replaceAll
    }

    /// Imports held localStorage entries from a backup
    /// under the records choice, exactly like the day
    /// records and cookies. The other kinds held for an
    /// origin in the backup stay as they are; a backup
    /// that carries them uses `importAllExtended`.
    static func importAll(
        _ imported: [String: [String: String]],
        mode: ImportMode
    ) {
        lock.lock()
        defer { lock.unlock() }
        if mode == .replaceAll {
            for snapshot in allSnapshotsLocked()
            where imported[snapshot.origin] == nil {
                if let fileURL = fileURL(
                    forOrigin: snapshot.origin) {
                    try? FileManager.default.removeItem(
                        at: fileURL)
                }
            }
        }
        for (origin, entries) in imported {
            let existing = loadLocked(origin: origin)
            var merged = mode == .replaceAll
                ? [:] : (existing?.entries ?? [:])
            for (key, value) in entries
            where value.utf8.count <= maxValueBytes
                && merged[key] == nil {
                merged[key] = value
            }
            guard merged.values.reduce(0, {
                $0 + $1.utf8.count
            }) <= maxTotalBytes else { continue }
            writeLocked(Snapshot(
                origin: origin, entries: merged,
                version: (existing?.version ?? 0) + 1,
                updatedAt: Date(),
                sessionEntries: existing?.sessionEntries,
                cookies: existing?.cookies,
                indexedDBJSON: existing?.indexedDBJSON,
                epoch: epoch))
        }
    }

    /// Imports everything held, all kinds, under the
    /// records choice. Size limits apply as on capture;
    /// a part that does not fit is left out.
    static func importAllExtended(
        _ imported: [HeldOriginData], mode: ImportMode
    ) {
        lock.lock()
        defer { lock.unlock() }
        if mode == .replaceAll, let directory = Self.directory {
            try? FileManager.default.removeItem(at: directory)
        }
        for data in imported {
            let existing = mode == .replaceAll
                ? nil : loadLocked(origin: data.origin)
            func mergedEntries(
                held: [String: String],
                incoming: [String: String]
            ) -> [String: String] {
                var merged = held
                for (key, value) in incoming
                where value.utf8.count <= maxValueBytes
                    && merged[key] == nil {
                    merged[key] = value
                }
                return merged
            }
            let local = mergedEntries(
                held: existing?.entries ?? [:],
                incoming: data.localEntries)
            let session = mergedEntries(
                held: existing?.sessionEntries ?? [:],
                incoming: data.sessionEntries)
            var cookies = existing?.cookies ?? []
            let cookieKeys = Set(cookies.map {
                $0.name + "|" + $0.path
            })
            for cookie in data.cookies
            where cookie.value.utf8.count <= maxValueBytes
                && !cookieKeys.contains(
                    cookie.name + "|" + cookie.path) {
                cookies.append(cookie)
            }
            var indexedDB = existing?.indexedDBJSON
            if indexedDB == nil,
               let incoming = data.indexedDBJSON,
               incoming.utf8.count <= maxTotalBytes,
               largestIndexedDBRecordBytes(incoming)
                <= maxValueBytes {
                indexedDB = incoming
            }
            let total = local.values.reduce(0) {
                    $0 + $1.utf8.count
                }
                + session.values.reduce(0) {
                    $0 + $1.utf8.count
                }
                + cookies.reduce(0) {
                    $0 + $1.name.utf8.count
                        + $1.value.utf8.count
                }
                + (indexedDB?.utf8.count ?? 0)
            guard total <= maxTotalBytes else { continue }
            writeLocked(Snapshot(
                origin: data.origin, entries: local,
                version: (existing?.version ?? 0) + 1,
                updatedAt: Date(),
                sessionEntries: session.isEmpty ? nil : session,
                cookies: cookies.isEmpty ? nil : cookies,
                indexedDBJSON: indexedDB,
                epoch: epoch))
        }
    }

    /// Caller must hold the lock.
    private static func writeLocked(_ snapshot: Snapshot) {
        guard let fileURL = fileURL(forOrigin: snapshot.origin),
              let directory = Self.directory,
              let data = try? JSONEncoder().encode(snapshot)
        else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    /// Drops everything held and starts a new clear
    /// generation, so captures from pages seeded before
    /// the clear are refused instead of seeding the
    /// records back.
    static func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        let heldEpoch = allSnapshotsLocked()
            .compactMap(\.epoch).max() ?? 0
        epoch = max(epoch, heldEpoch) + 1
        if let directory = Self.directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}

/// Builds the document-start script that seeds held records and
/// captures writes for one origin. Installed before every load
/// (live or saved page) so the seed matches the page being shown,
/// and run in every frame so same-origin embedded frames are
/// bridged too.
enum SavedPageStorageBridge {
    static let messageHandlerName = "savedPageStorage"

    /// Synchronous snapshot of the current page, for the
    /// caller that pulls records before switching loads.
    /// Includes the last IndexedDB dump the bridge took;
    /// `flushScript` takes a fresh one.
    static let snapshotScript =
        "window.__savedPageStorageSnapshot"
        + " ? window.__savedPageStorageSnapshot(false) : null"

    /// Body for `callAsyncJavaScript`: waits for a fresh
    /// IndexedDB dump, then returns the capture payload as
    /// a JSON string for `handleCapture`. This is the
    /// collect-before-leaving path; the pagehide /
    /// visibility posts are only the safety net, because
    /// an asynchronous dump may not finish while the page
    /// is being torn down.
    static let flushScript =
        "return window.__savedPageStorageFlush"
        + " ? await window.__savedPageStorageFlush() : null;"

    static func userScript(forOrigin origin: String) -> WKUserScript {
        let snapshot = SavedPageStorageStore.load(origin: origin)
        let localJSON = jsonLiteral(snapshot?.entries ?? [:])
        let sessionJSON = jsonLiteral(
            snapshot?.sessionEntries ?? [:])
        let cookiesJSON = jsonLiteral(snapshot?.cookies ?? [])
        let indexedDBJSON = snapshot?.indexedDBJSON
            .map { jsonLiteral($0) } ?? "null"
        let originJSON = jsonLiteral(origin)
        let seedVersion = snapshot?.version ?? 0
        let epoch = max(
            snapshot?.epoch ?? 0,
            SavedPageStorageStore.currentEpoch())
        let source = """
        (function() {
          if (window.__savedPageStorageBridge) return;
          window.__savedPageStorageBridge = true;
          var expectedOrigin = \(originJSON);
          if (location.origin !== expectedOrigin) return;
          var seedVersion = \(seedVersion);
          var epoch = \(epoch);
          var heldLocal = \(localJSON);
          var heldSession = \(sessionJSON);
          var heldCookies = \(cookiesJSON);
          var heldIndexedDB = \(indexedDBJSON);
          function mergeJSON(a, b) {
            if (a && b && typeof a === 'object' && typeof b === 'object' && !Array.isArray(a) && !Array.isArray(b)) {
              var out = {};
              Object.keys(a).forEach(function(k) { out[k] = a[k]; });
              Object.keys(b).forEach(function(k) {
                out[k] = (k in out) ? mergeJSON(out[k], b[k]) : b[k];
              });
              return out;
            }
            if (Array.isArray(a) && Array.isArray(b)) {
              var seen = {}, result = [];
              a.concat(b).forEach(function(el) {
                var id = JSON.stringify(el);
                if (!seen[id]) { seen[id] = true; result.push(el); }
              });
              return result;
            }
            return b;
          }
          function mergedValue(existing, heldValue) {
            try {
              return JSON.stringify(mergeJSON(JSON.parse(existing), JSON.parse(heldValue)));
            } catch (e) {
              return heldValue;
            }
          }
          var local = null, session = null;
          try { local = window.localStorage; } catch (e) {}
          try { session = window.sessionStorage; } catch (e) {}
          if (!local && !session) return;
          var proto = window.Storage ? window.Storage.prototype : null;
          if (!proto) return;
          var rawSet = proto.setItem, rawRemove = proto.removeItem, rawClear = proto.clear;
          function seed(storage, held) {
            if (!storage) return;
            try {
              Object.keys(held).forEach(function(key) {
                var existing = null;
                try { existing = storage.getItem(key); } catch (e) {}
                var value = (existing === null || existing === held[key])
                  ? held[key] : mergedValue(existing, held[key]);
                if (value !== existing) {
                  try { rawSet.call(storage, key, value); } catch (e) {}
                }
              });
            } catch (e) {}
          }
          // Seed before the page's own scripts read anything:
          // union-merge held entries with whatever this container
          // already has, so neither side's records disappear.
          seed(local, heldLocal);
          seed(session, heldSession);
          // Cookies: seed only names the page does not already
          // have, so a live newer value is never overwritten.
          try {
            var present = {};
            document.cookie.split(';').forEach(function(part) {
              var eq = part.indexOf('=');
              if (eq > 0) present[part.slice(0, eq).trim()] = true;
            });
            heldCookies.forEach(function(cookie) {
              if (present[cookie.name]) return;
              var text = cookie.name + '=' + encodeURIComponent(cookie.value)
                + '; path=' + (cookie.path || '/');
              if (cookie.expiresAt) {
                text += '; expires=' + new Date((cookie.expiresAt + 978307200) * 1000).toUTCString();
              }
              if (location.protocol === 'https:') text += '; Secure';
              document.cookie = text;
            });
          } catch (e) {}
          var deletedLocalKeys = [], deletedSessionKeys = [];
          var timer = null, idbTimer = null;
          // True while a captured write has not been posted
          // yet (the initial seeded-state capture included).
          var dirty = false;
          var lastPostedSession = null, lastPostedCookies = null;
          var cachedIndexedDB = null, cachedIndexedDBStatus = null;
          var indexedDBDirty = true;
          function snapshotOf(storage) {
            var entries = {};
            if (!storage) return entries;
            try {
              for (var i = 0; i < storage.length; i++) {
                var key = storage.key(i);
                if (key !== null) entries[key] = storage.getItem(key);
              }
            } catch (e) {}
            return entries;
          }
          function cookieSnapshot() {
            var cookies = [];
            try {
              document.cookie.split(';').forEach(function(part) {
                var eq = part.indexOf('=');
                if (eq <= 0) return;
                var name = part.slice(0, eq).trim();
                var value = part.slice(eq + 1).trim();
                try { value = decodeURIComponent(value); } catch (e) {}
                if (name) cookies.push({name: name, value: value, path: '/'});
              });
            } catch (e) {}
            return cookies;
          }
          function payload() {
            var body = {
              origin: location.origin,
              seedVersion: seedVersion,
              epoch: epoch,
              entries: snapshotOf(local),
              deletedKeys: deletedLocalKeys,
              deletedSessionKeys: deletedSessionKeys
            };
            var sessionEntries = snapshotOf(session);
            var sessionText = JSON.stringify(sessionEntries);
            if (sessionText !== lastPostedSession) {
              body.sessionEntries = sessionEntries;
              lastPostedSession = sessionText;
            }
            var cookies = cookieSnapshot();
            var cookiesText = JSON.stringify(cookies);
            if (cookiesText !== lastPostedCookies) {
              body.cookies = cookies;
              lastPostedCookies = cookiesText;
            }
            if (indexedDBDirty) {
              if (cachedIndexedDBStatus) {
                body.indexedDBRejection = cachedIndexedDBStatus;
              } else if (cachedIndexedDB !== null) {
                body.indexedDBJSON = cachedIndexedDB;
              }
            }
            return body;
          }
          function post() {
            timer = null;
            try {
              window.webkit.messageHandlers.\(messageHandlerName).postMessage(payload());
              dirty = false;
              indexedDBDirty = false;
            } catch (e) {}
            deletedLocalKeys = [];
            deletedSessionKeys = [];
          }
          function schedule() {
            dirty = true;
            if (timer !== null) clearTimeout(timer);
            timer = setTimeout(post, 250);
          }
          window.__savedPageStorageSnapshot = function(onlyIfChanged) {
            if (onlyIfChanged && !dirty && !indexedDBDirty) return null;
            return JSON.stringify(payload());
          };
          proto.setItem = function(key, value) {
            var result = rawSet.apply(this, arguments);
            if (this === local || this === session) schedule();
            return result;
          };
          proto.removeItem = function(key) {
            var result = rawRemove.apply(this, arguments);
            if (this === local) { deletedLocalKeys.push(String(key)); schedule(); }
            if (this === session) { deletedSessionKeys.push(String(key)); schedule(); }
            return result;
          };
          proto.clear = function() {
            var keys = [];
            if (this === local || this === session) {
              try {
                for (var i = 0; i < this.length; i++) {
                  var key = this.key(i);
                  if (key !== null) keys.push(key);
                }
              } catch (e) {}
            }
            var result = rawClear.apply(this, arguments);
            if (this === local) { deletedLocalKeys = deletedLocalKeys.concat(keys); schedule(); }
            if (this === session) { deletedSessionKeys = deletedSessionKeys.concat(keys); schedule(); }
            return result;
          };
          // ---- IndexedDB ----
          var MAX_TOTAL = 8 * 1024 * 1024;
          var MAX_VALUE = 4 * 1024 * 1024;
          function bytesToBase64(buffer) {
            var bytes = new Uint8Array(buffer), text = '';
            for (var i = 0; i < bytes.length; i += 32768) {
              text += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768));
            }
            return btoa(text);
          }
          function base64ToBytes(text) {
            var binary = atob(text), bytes = new Uint8Array(binary.length);
            for (var i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
            return bytes;
          }
          function encodeValue(value) {
            if (value === null) return Promise.resolve({t: 'null'});
            if (value === undefined) return Promise.resolve({t: 'undefined'});
            var type = typeof value;
            if (type === 'string') return Promise.resolve({t: 'string', v: value});
            if (type === 'number') return Promise.resolve({t: 'number', v: value});
            if (type === 'boolean') return Promise.resolve({t: 'bool', v: value});
            if (type === 'bigint') return Promise.resolve({t: 'bigint', v: String(value)});
            if (value instanceof Date) return Promise.resolve({t: 'date', v: value.getTime()});
            if (value instanceof ArrayBuffer) return Promise.resolve({t: 'buffer', v: bytesToBase64(value)});
            if (ArrayBuffer.isView(value)) {
              return Promise.resolve({t: 'typed', name: value.constructor.name,
                v: bytesToBase64(value.buffer.slice(value.byteOffset, value.byteOffset + value.byteLength))});
            }
            if (typeof Blob !== 'undefined' && value instanceof Blob) {
              return value.arrayBuffer().then(function(buffer) {
                return {t: 'blob', type: value.type, name: value.name || null,
                  v: bytesToBase64(buffer)};
              });
            }
            if (Array.isArray(value)) {
              return Promise.all(value.map(encodeValue)).then(function(items) {
                return {t: 'array', v: items};
              });
            }
            if (value instanceof Map) {
              var entries = [];
              value.forEach(function(v, k) { entries.push([k, v]); });
              return Promise.all(entries.map(function(pair) {
                return Promise.all([encodeValue(pair[0]), encodeValue(pair[1])]);
              })).then(function(pairs) { return {t: 'map', v: pairs}; });
            }
            if (value instanceof Set) {
              var items = [];
              value.forEach(function(v) { items.push(v); });
              return Promise.all(items.map(encodeValue)).then(function(encoded) {
                return {t: 'set', v: encoded};
              });
            }
            if (type === 'object') {
              var keys = Object.keys(value);
              return Promise.all(keys.map(function(key) {
                return encodeValue(value[key]);
              })).then(function(encoded) {
                var out = {};
                keys.forEach(function(key, i) { out[key] = encoded[i]; });
                return {t: 'object', v: out};
              });
            }
            return Promise.reject(new Error('unsupported'));
          }
          function decodeValue(encoded) {
            if (!encoded || typeof encoded !== 'object') return null;
            switch (encoded.t) {
              case 'null': return null;
              case 'undefined': return undefined;
              case 'string': case 'number': case 'bool': return encoded.v;
              case 'bigint': return BigInt(encoded.v);
              case 'date': return new Date(encoded.v);
              case 'buffer': return base64ToBytes(encoded.v).buffer;
              case 'typed': {
                var bytes = base64ToBytes(encoded.v);
                var Ctor = window[encoded.name] || Uint8Array;
                return new Ctor(bytes.buffer);
              }
              case 'blob': {
                var blobBytes = base64ToBytes(encoded.v);
                if (encoded.name && typeof File !== 'undefined') {
                  return new File([blobBytes], encoded.name, {type: encoded.type || ''});
                }
                return new Blob([blobBytes], {type: encoded.type || ''});
              }
              case 'array': return encoded.v.map(decodeValue);
              case 'map': return new Map(encoded.v.map(function(pair) {
                return [decodeValue(pair[0]), decodeValue(pair[1])];
              }));
              case 'set': return new Set(encoded.v.map(decodeValue));
              case 'object': {
                var out = {};
                Object.keys(encoded.v).forEach(function(key) {
                  out[key] = decodeValue(encoded.v[key]);
                });
                return out;
              }
              default: return null;
            }
          }
          function requestPromise(request) {
            return new Promise(function(resolve, reject) {
              request.onsuccess = function() { resolve(request.result); };
              request.onerror = function() { reject(request.error); };
            });
          }
          function openDatabase(name, version, stores) {
            return new Promise(function(resolve, reject) {
              var request = version ? indexedDB.open(name, version) : indexedDB.open(name);
              request.onupgradeneeded = function() {
                var db = request.result;
                (stores || []).forEach(function(store) {
                  if (!db.objectStoreNames.contains(store.name)) {
                    var options = {};
                    if (store.keyPath) options.keyPath = store.keyPath;
                    if (store.autoIncrement) options.autoIncrement = true;
                    db.createObjectStore(store.name, options);
                  }
                });
              };
              request.onsuccess = function() { resolve(request.result); };
              request.onerror = function() { reject(request.error); };
              request.onblocked = function() { reject(new Error('blocked')); };
            });
          }
          function restoreIndexedDB() {
            if (!heldIndexedDB || !window.indexedDB) return Promise.resolve();
            var dump;
            try { dump = JSON.parse(heldIndexedDB); } catch (e) { return Promise.resolve(); }
            var chain = Promise.resolve();
            (dump.databases || []).forEach(function(database) {
              chain = chain.then(function() {
                return openDatabase(database.name, database.version, database.stores)
                  .then(function(db) {
                    var writes = [];
                    (database.stores || []).forEach(function(store) {
                      if (!db.objectStoreNames.contains(store.name)) return;
                      var tx = db.transaction(store.name, 'readwrite');
                      var objectStore = tx.objectStore(store.name);
                      (store.records || []).forEach(function(record) {
                        try {
                          var value = decodeValue(record.value);
                          if (store.keyPath) objectStore.put(value);
                          else objectStore.put(value, decodeValue(record.key));
                        } catch (e) {}
                      });
                      writes.push(new Promise(function(resolve) {
                        tx.oncomplete = resolve;
                        tx.onerror = resolve;
                        tx.onabort = resolve;
                      }));
                    });
                    return Promise.all(writes).then(function() { db.close(); });
                  })
                  .catch(function() {});
              });
            });
            return chain;
          }
          function dumpStore(db, storeName) {
            return new Promise(function(resolve) {
              var tx = db.transaction(storeName, 'readonly');
              var store = tx.objectStore(storeName);
              var info = {name: storeName, keyPath: store.keyPath,
                autoIncrement: !!store.autoIncrement, records: []};
              var cursorRequest = store.openCursor();
              var pending = [];
              cursorRequest.onsuccess = function() {
                var cursor = cursorRequest.result;
                if (!cursor) {
                  Promise.all(pending).then(function(records) {
                    if (records.indexOf(null) >= 0) { resolve(null); return; }
                    info.records = records;
                    resolve(info);
                  });
                  return;
                }
                var key = cursor.key, value = cursor.value;
                pending.push(Promise.all([encodeValue(key), encodeValue(value)])
                  .then(function(pair) { return {key: pair[0], value: pair[1]}; })
                  .catch(function() { return null; }));
                cursor.continue();
              };
              cursorRequest.onerror = function() { resolve(info); };
            });
          }
          function dumpIndexedDB() {
            if (!window.indexedDB) {
              return Promise.resolve({status: 'unavailable'});
            }
            var namesPromise;
            if (indexedDB.databases) {
              namesPromise = indexedDB.databases().then(function(list) {
                return list.filter(function(item) { return item.name; });
              });
            } else if (heldIndexedDB) {
              try {
                namesPromise = Promise.resolve(
                  (JSON.parse(heldIndexedDB).databases || []).map(function(db) {
                    return {name: db.name, version: db.version};
                  }));
              } catch (e) { namesPromise = Promise.resolve([]); }
            } else {
              namesPromise = Promise.resolve([]);
            }
            return namesPromise.then(function(list) {
              var chain = Promise.resolve([]);
              list.forEach(function(item) {
                chain = chain.then(function(databases) {
                  return openDatabase(item.name, null, null).then(function(db) {
                    var storeNames = [];
                    for (var i = 0; i < db.objectStoreNames.length; i++) {
                      storeNames.push(db.objectStoreNames[i]);
                    }
                    var version = db.version;
                    var storeChain = Promise.resolve([]);
                    storeNames.forEach(function(storeName) {
                      storeChain = storeChain.then(function(stores) {
                        return dumpStore(db, storeName).then(function(info) {
                          if (!info) throw new Error('unsupported');
                          stores.push(info);
                          return stores;
                        });
                      });
                    });
                    return storeChain.then(function(stores) {
                      db.close();
                      databases.push({name: item.name, version: version, stores: stores});
                      return databases;
                    });
                  }).catch(function() { return databases; });
                });
              });
              return chain;
            }).then(function(databases) {
              var text = JSON.stringify({databases: databases});
              if (text.length > MAX_TOTAL) return {status: 'tooLarge'};
              var tooLarge = false;
              databases.forEach(function(db) {
                db.stores.forEach(function(store) {
                  store.records.forEach(function(record) {
                    if (JSON.stringify(record).length > MAX_VALUE) tooLarge = true;
                  });
                });
              });
              if (tooLarge) return {status: 'tooLarge'};
              return {json: text};
            }).catch(function() { return {status: 'unsupported'}; });
          }
          function refreshIndexedDBCache() {
            return dumpIndexedDB().then(function(result) {
              if (result.json !== undefined) {
                if (result.json !== cachedIndexedDB) indexedDBDirty = true;
                cachedIndexedDB = result.json;
                cachedIndexedDBStatus = null;
              } else {
                cachedIndexedDBStatus = result.status;
                indexedDBDirty = true;
              }
              return result;
            });
          }
          function scheduleIndexedDBDump() {
            if (idbTimer !== null) clearTimeout(idbTimer);
            idbTimer = setTimeout(function() {
              idbTimer = null;
              refreshIndexedDBCache().then(function() { schedule(); });
            }, 500);
          }
          try {
            if (window.IDBObjectStore) {
              ['put', 'add', 'delete', 'clear'].forEach(function(method) {
                var raw = IDBObjectStore.prototype[method];
                if (!raw) return;
                IDBObjectStore.prototype[method] = function() {
                  var result = raw.apply(this, arguments);
                  scheduleIndexedDBDump();
                  return result;
                };
              });
            }
          } catch (e) {}
          window.__savedPageStorageFlush = function() {
            return refreshIndexedDBCache().then(function() {
              var body = payload();
              dirty = false;
              indexedDBDirty = false;
              deletedLocalKeys = [];
              deletedSessionKeys = [];
              return JSON.stringify(body);
            });
          };
          // Restore first, then capture the seeded/merged state
          // once the page settles, so records that only existed
          // on this side are held too.
          restoreIndexedDB().then(function() {
            return refreshIndexedDBCache();
          }).then(function() { schedule(); });
          if (document.readyState === 'complete') { schedule(); }
          else { window.addEventListener('load', schedule); }
          document.addEventListener('visibilitychange', function() {
            if (document.visibilityState === 'hidden') {
              refreshIndexedDBCache().then(function() { post(); });
              post();
            }
          });
          window.addEventListener('pagehide', post);
        })();
        """
        return WKUserScript(
            source: source, injectionTime: .atDocumentStart,
            forMainFrameOnly: false)
    }

    /// One script per held origin, so embedded frames of a
    /// held origin other than the main page's are bridged
    /// too. Install these instead of (or beside) the single
    /// origin script; each script still checks its frame's
    /// origin before doing anything.
    static func userScriptsForAllHeldOrigins() -> [WKUserScript] {
        SavedPageStorageStore.heldOrigins().map {
            userScript(forOrigin: $0)
        }
    }

    private static func jsonLiteral<T: Encodable>(_ value: T) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else { return "null" }
        return text
    }

    /// Parses a capture payload from the script message handler or
    /// from evaluating the snapshot / flush script. Returns the
    /// capture result so a caller collecting before leaving can
    /// show what could not be held.
    @discardableResult
    static func handleCapture(
        _ body: Any
    ) -> SavedPageStorageStore.CaptureResult? {
        let object: [String: Any]?
        if let dict = body as? [String: Any] {
            object = dict
        } else if let text = body as? String,
                  let data = text.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            object = parsed
        } else {
            object = nil
        }
        guard let object,
              let origin = object["origin"] as? String
        else { return nil }
        func entries(_ key: String) -> [String: String]? {
            guard let raw = object[key] as? [String: Any]
            else { return nil }
            var result: [String: String] = [:]
            for (entryKey, value) in raw {
                if let text = value as? String {
                    result[entryKey] = text
                }
            }
            return result
        }
        var cookies: [SavedPageStorageStore.HeldCookie]? = nil
        if let rawCookies = object["cookies"] as? [Any] {
            cookies = rawCookies.compactMap { raw in
                guard let dict = raw as? [String: Any],
                      let name = dict["name"] as? String,
                      let value = dict["value"] as? String
                else { return nil }
                return SavedPageStorageStore.HeldCookie(
                    name: name, value: value,
                    path: dict["path"] as? String ?? "/",
                    expiresAt: (dict["expiresAt"] as? NSNumber)
                        .map {
                            Date(timeIntervalSince1970:
                                $0.doubleValue)
                        })
            }
        }
        return SavedPageStorageStore.capture(
            SavedPageStorageStore.Capture(
                origin: origin,
                localEntries: entries("entries"),
                sessionEntries: entries("sessionEntries"),
                cookies: cookies,
                indexedDBJSON: object["indexedDBJSON"] as? String,
                indexedDBRejection: object["indexedDBRejection"]
                    as? String,
                deletedLocalKeys: (object["deletedKeys"]
                    as? [Any])?.compactMap { $0 as? String }
                    ?? [],
                deletedSessionKeys: (object["deletedSessionKeys"]
                    as? [Any])?.compactMap { $0 as? String }
                    ?? [],
                seedVersion: (object["seedVersion"]
                    as? NSNumber)?.intValue ?? 0,
                epoch: (object["epoch"] as? NSNumber)?.intValue))
    }
}

/// WKUserContentController retains its message handlers; this proxy
/// keeps the WebPage (which owns the web view) out of a retain
/// cycle. Captures are handled without touching the page, so the
/// proxy needs no reference back.
final class SavedPageStorageMessageHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == SavedPageStorageBridge.messageHandlerName else { return }
        SavedPageStorageBridge.handleCapture(message.body)
    }
}
