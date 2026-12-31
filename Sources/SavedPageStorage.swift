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

    /// One IndexedDB record (or whole store) the page
    /// deleted. Kept as a tombstone so a stale page that
    /// still holds the record cannot seed it back.
    /// `keyJSON` is the type-tagged key from the dump,
    /// serialized with sorted keys; nil with `clear`
    /// means the whole store was cleared.
    struct IndexedDBDeletion: Codable, Equatable, Hashable {
        var database: String
        var store: String
        var keyJSON: String? = nil
        var clear: Bool = false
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
        /// Tombstones: keys / cookies / IndexedDB records
        /// deleted on a page. Seeding removes them from
        /// the real container instead of only merging
        /// what is held, so a deletion is not undone by
        /// a container (or a stale page) that still has
        /// the old record. Optional so snapshots written
        /// before tombstones existed still decode.
        var deletedLocalKeys: [String]? = nil
        var deletedSessionKeys: [String]? = nil
        /// "name|path" identities, as in capture merging.
        var deletedCookies: [String]? = nil
        var deletedIndexedDB: [IndexedDBDeletion]? = nil
    }

    /// Everything held for one origin, for backup / restore.
    struct HeldOriginData: Codable, Equatable {
        var origin: String
        var localEntries: [String: String]
        var sessionEntries: [String: String] = [:]
        var cookies: [HeldCookie] = []
        var indexedDBJSON: String? = nil
        var deletedLocalKeys: [String]? = nil
        var deletedSessionKeys: [String]? = nil
        var deletedCookies: [String]? = nil
        var deletedIndexedDB: [IndexedDBDeletion]? = nil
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
        /// Keys this page set again after they had been
        /// deleted (tombstoned) before it was seeded, so
        /// the tombstone can be lifted for exactly those.
        var restoredLocalKeys: [String] = []
        var restoredSessionKeys: [String] = []
        var deletedIndexedDB: [IndexedDBDeletion] = []
        var restoredIndexedDB: [IndexedDBDeletion] = []
        /// Which bridge instance sent this capture, so
        /// the version acknowledgement only reaches the
        /// page that was actually captured.
        var bridgeID: String? = nil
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
        /// Bridge instance that sent the capture, echoed
        /// back so its seed version can be advanced.
        var bridgeID: String? = nil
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
    /// intends; what disappeared becomes a tombstone. When
    /// another page has captured since (stale seed), values are
    /// union-merged instead so concurrent edits cannot erase
    /// each other, but explicit deletions from either side are
    /// honoured through the tombstones: a stale page neither
    /// overwrites newer records nor seeds deleted ones back.
    /// The capturing page's seed version is advanced by the
    /// acknowledgement, so its own next capture is not stale.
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
                staleEpoch: true, version: version,
                bridgeID: capture.bridgeID)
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

        // Tombstones meet the merged entries. A current
        // page's snapshot is authoritative: keys it no
        // longer has were deleted, keys it has again are
        // restored. A stale page only lifts a tombstone
        // for a key it explicitly set after seeding;
        // merely still holding an old value does not.
        // Explicit deletions win over the union merge
        // unless the same capture has the key again.
        func reconciled(
            entries: [String: String],
            held: [String: String],
            incoming: [String: String]?,
            deleted: [String],
            restored: [String],
            tombstones: Set<String>
        ) -> (entries: [String: String],
              tombstones: Set<String>) {
            var entries = entries
            var tombstones = tombstones
            if let incoming {
                if stale {
                    tombstones.subtract(restored)
                } else {
                    tombstones.subtract(incoming.keys)
                    tombstones.formUnion(
                        held.keys.filter {
                            incoming[$0] == nil
                        })
                }
                tombstones.formUnion(
                    deleted.filter { incoming[$0] == nil })
                for key in restored {
                    if let value = incoming[key],
                       value.utf8.count <= maxValueBytes {
                        entries[key] = value
                        tombstones.remove(key)
                    }
                }
            } else {
                tombstones.formUnion(deleted)
            }
            for key in tombstones {
                entries.removeValue(forKey: key)
            }
            return (entries, tombstones)
        }
        let localReconciled = reconciled(
            entries: local,
            held: existing?.entries ?? [:],
            incoming: capture.localEntries,
            deleted: capture.deletedLocalKeys,
            restored: capture.restoredLocalKeys,
            tombstones: Set(existing?.deletedLocalKeys ?? []))
        local = localReconciled.entries
        var deletedLocalKeys = localReconciled.tombstones
        let sessionReconciled = reconciled(
            entries: session,
            held: existing?.sessionEntries ?? [:],
            incoming: capture.sessionEntries,
            deleted: capture.deletedSessionKeys,
            restored: capture.restoredSessionKeys,
            tombstones: Set(
                existing?.deletedSessionKeys ?? []))
        session = sessionReconciled.entries
        var deletedSessionKeys = sessionReconciled.tombstones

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
        var deletedCookies = Set(existing?.deletedCookies ?? [])
        if let incoming = capture.cookies {
            if !stale {
                // Present in the raw snapshot counts even
                // when too large to hold, so a refused
                // cookie is not tombstoned and deleted
                // from the real container.
                let present = Set(incoming.map {
                    $0.name + "|" + $0.path
                })
                deletedCookies.subtract(present)
                deletedCookies.formUnion(
                    (existing?.cookies ?? []).map {
                        $0.name + "|" + $0.path
                    }.filter { !present.contains($0) })
            }
            cookies.removeAll {
                deletedCookies.contains(
                    $0.name + "|" + $0.path)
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
        var deletedIndexedDB = Set(
            existing?.deletedIndexedDB ?? [])
        let deletedIndexedDBBeforeCapture = deletedIndexedDB
        deletedIndexedDB.subtract(capture.restoredIndexedDB)
        // A whole-store clear is applied to this capture
        // but not kept as a tombstone: it would delete
        // records created after the clear as well. The
        // records it removed are tombstoned one by one
        // below (from the held dump, and from the
        // bridge's cached dump in the payload).
        deletedIndexedDB.formUnion(
            capture.deletedIndexedDB.filter { !$0.clear })
        if !stale,
           capture.indexedDBRejection == nil,
           let incoming = capture.indexedDBJSON,
           incoming.utf8.count <= maxTotalBytes,
           largestIndexedDBRecordBytes(incoming)
            <= maxValueBytes,
           let held = existing?.indexedDBJSON {
            deletedIndexedDB.formUnion(
                indexedDBDeletions(
                    from: held, absentFrom: incoming))
        }
        if let current = indexedDB {
            indexedDB = applyingIndexedDBDeletions(
                deletedIndexedDB.union(
                    capture.deletedIndexedDB.filter(\.clear)),
                to: current) ?? current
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
            // The dump part was refused, so deletions
            // derived from it are refused too; explicit
            // deletions the bridge reported stay.
            deletedIndexedDB = deletedIndexedDBBeforeCapture
                .subtracting(capture.restoredIndexedDB)
                .union(capture.deletedIndexedDB.filter {
                    !$0.clear
                })
            if !rejected.contains("indexedDB") {
                rejected.append("indexedDB")
            }
        }
        if totalBytes() > maxTotalBytes,
           cookies != (existing?.cookies ?? []) {
            cookies = existing?.cookies ?? []
            deletedCookies = Set(existing?.deletedCookies ?? [])
            if !rejected.contains("cookies") {
                rejected.append("cookies")
            }
        }
        if totalBytes() > maxTotalBytes,
           session != (existing?.sessionEntries ?? [:]) {
            session = existing?.sessionEntries ?? [:]
            deletedSessionKeys = Set(
                existing?.deletedSessionKeys ?? [])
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
            deletedLocalKeys = Set(
                existing?.deletedLocalKeys ?? [])
            if capture.localEntries != nil,
               !rejected.contains("localStorage") {
                rejected.append("localStorage")
            }
        }

        let unchanged = local == (existing?.entries ?? [:])
            && session == (existing?.sessionEntries ?? [:])
            && cookies == (existing?.cookies ?? [])
            && indexedDB == existing?.indexedDBJSON
            && deletedLocalKeys
                == Set(existing?.deletedLocalKeys ?? [])
            && deletedSessionKeys
                == Set(existing?.deletedSessionKeys ?? [])
            && deletedCookies
                == Set(existing?.deletedCookies ?? [])
            && deletedIndexedDB
                == Set(existing?.deletedIndexedDB ?? [])
        let result: CaptureResult
        if unchanged {
            result = CaptureResult(
                stored: false, rejectedKinds: rejected,
                staleEpoch: false,
                version: existing?.version ?? 0,
                bridgeID: capture.bridgeID)
        } else {
            let snapshot = Snapshot(
                origin: capture.origin,
                entries: local,
                version: (existing?.version ?? 0) + 1,
                updatedAt: Date(),
                sessionEntries: session.isEmpty ? nil : session,
                cookies: cookies.isEmpty ? nil : cookies,
                indexedDBJSON: indexedDB,
                epoch: epoch,
                deletedLocalKeys: deletedLocalKeys.isEmpty
                    ? nil : deletedLocalKeys.sorted(),
                deletedSessionKeys: deletedSessionKeys.isEmpty
                    ? nil : deletedSessionKeys.sorted(),
                deletedCookies: deletedCookies.isEmpty
                    ? nil : deletedCookies.sorted(),
                deletedIndexedDB: deletedIndexedDB.isEmpty
                    ? nil : deletedIndexedDB.sorted {
                        ($0.database, $0.store, $0.keyJSON ?? "")
                            < ($1.database, $1.store,
                               $1.keyJSON ?? "")
                    })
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
                staleEpoch: false, version: snapshot.version,
                bridgeID: capture.bridgeID)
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
            jsonIdentity(value)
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

    /// Records present in `held` but absent from
    /// `incoming`, as tombstones. Used when a current
    /// page's fresh dump replaces the held one, so the
    /// records it deleted stay deleted even if a stale
    /// page still holds them.
    private static func indexedDBDeletions(
        from held: String, absentFrom incoming: String
    ) -> Set<IndexedDBDeletion> {
        func identities(
            _ json: String
        ) -> [String: IndexedDBDeletion]? {
            guard let root = try? JSONSerialization
                .jsonObject(with: Data(json.utf8))
                    as? [String: Any],
                let databases = root["databases"]
                    as? [[String: Any]]
            else { return nil }
            var result: [String: IndexedDBDeletion] = [:]
            for database in databases {
                guard let name = database["name"] as? String
                else { continue }
                for store in database["stores"]
                    as? [[String: Any]] ?? [] {
                    guard let storeName = store["name"]
                        as? String else { continue }
                    for record in store["records"]
                        as? [[String: Any]] ?? [] {
                        let key = record["key"] ?? NSNull()
                        let identity = name + "\u{1}"
                            + storeName + "\u{1}"
                            + jsonIdentity(key)
                        let keyJSON = (try? JSONSerialization
                            .data(
                                withJSONObject: key,
                                options: [.sortedKeys]))
                            .flatMap {
                                String(data: $0, encoding: .utf8)
                            }
                        result[identity] = IndexedDBDeletion(
                            database: name, store: storeName,
                            keyJSON: keyJSON)
                    }
                }
            }
            return result
        }
        guard let heldRecords = identities(held),
              let incomingRecords = identities(incoming)
        else { return [] }
        return Set(heldRecords.compactMap { identity, deletion in
            incomingRecords[identity] == nil ? deletion : nil
        })
    }

    /// Removes tombstoned records from a dump. Nil when
    /// the dump cannot be read; the caller then keeps
    /// the dump as it was rather than losing it.
    private static func applyingIndexedDBDeletions(
        _ deletions: Set<IndexedDBDeletion>, to json: String
    ) -> String? {
        guard !deletions.isEmpty else { return json }
        guard let root = try? JSONSerialization.jsonObject(
            with: Data(json.utf8)) as? [String: Any],
            var databases = root["databases"]
                as? [[String: Any]]
        else { return nil }
        var clearedStores: Set<String> = []
        var deletedRecords: Set<String> = []
        for deletion in deletions {
            let storeIdentity = deletion.database + "\u{1}"
                + deletion.store
            if deletion.clear {
                clearedStores.insert(storeIdentity)
            } else if let keyJSON = deletion.keyJSON,
                      let key = try? JSONSerialization
                        .jsonObject(with: Data(keyJSON.utf8)) {
                deletedRecords.insert(
                    storeIdentity + "\u{1}" + jsonIdentity(key))
            }
        }
        for databaseIndex in databases.indices {
            guard let name = databases[databaseIndex]["name"]
                as? String else { continue }
            var stores = databases[databaseIndex]["stores"]
                as? [[String: Any]] ?? []
            for storeIndex in stores.indices {
                guard let storeName = stores[storeIndex]["name"]
                    as? String else { continue }
                let storeIdentity = name + "\u{1}" + storeName
                var records = stores[storeIndex]["records"]
                    as? [[String: Any]] ?? []
                if clearedStores.contains(storeIdentity) {
                    records = []
                } else {
                    records.removeAll { record in
                        deletedRecords.contains(
                            storeIdentity + "\u{1}"
                                + jsonIdentity(
                                    record["key"] ?? NSNull()))
                    }
                }
                stores[storeIndex]["records"] = records
            }
            databases[databaseIndex]["stores"] = stores
        }
        guard let data = try? JSONSerialization.data(
            withJSONObject: ["databases": databases],
            options: [.sortedKeys]),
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
        // Sorted keys: dictionary order must not make the
        // same record look like two different ones.
        if let data = try? JSONSerialization.data(
            withJSONObject: [value], options: [.sortedKeys]),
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
                indexedDBJSON: snapshot.indexedDBJSON,
                deletedLocalKeys: snapshot.deletedLocalKeys,
                deletedSessionKeys: snapshot.deletedSessionKeys,
                deletedCookies: snapshot.deletedCookies,
                deletedIndexedDB: snapshot.deletedIndexedDB)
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
            // Tombstones: an added restore must not seed
            // back what was deleted here; a replacing
            // restore deletes what the backup no longer
            // has. The other kinds keep their tombstones.
            var deletedLocalKeys = Set(
                existing?.deletedLocalKeys ?? [])
            if mode == .replaceAll {
                deletedLocalKeys.subtract(entries.keys)
                deletedLocalKeys.formUnion(
                    (existing?.entries ?? [:]).keys.filter {
                        entries[$0] == nil
                    })
            } else {
                for key in deletedLocalKeys {
                    merged.removeValue(forKey: key)
                }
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
                epoch: epoch,
                deletedLocalKeys: deletedLocalKeys.isEmpty
                    ? nil : deletedLocalKeys.sorted(),
                deletedSessionKeys: existing?.deletedSessionKeys,
                deletedCookies: existing?.deletedCookies,
                deletedIndexedDB: existing?.deletedIndexedDB))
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
            var local = mergedEntries(
                held: existing?.entries ?? [:],
                incoming: data.localEntries)
            var session = mergedEntries(
                held: existing?.sessionEntries ?? [:],
                incoming: data.sessionEntries)
            // Tombstones from both sides apply, except
            // where the backup itself holds the record
            // again (it was restored after deletion).
            var deletedLocalKeys = Set(
                existing?.deletedLocalKeys ?? [])
                .union(data.deletedLocalKeys ?? [])
            deletedLocalKeys.subtract(data.localEntries.keys)
            for key in deletedLocalKeys {
                local.removeValue(forKey: key)
            }
            var deletedSessionKeys = Set(
                existing?.deletedSessionKeys ?? [])
                .union(data.deletedSessionKeys ?? [])
            deletedSessionKeys.subtract(data.sessionEntries.keys)
            for key in deletedSessionKeys {
                session.removeValue(forKey: key)
            }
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
            var deletedCookies = Set(
                existing?.deletedCookies ?? [])
                .union(data.deletedCookies ?? [])
            deletedCookies.subtract(data.cookies.map {
                $0.name + "|" + $0.path
            })
            cookies.removeAll {
                deletedCookies.contains(
                    $0.name + "|" + $0.path)
            }
            var indexedDB = existing?.indexedDBJSON
            if indexedDB == nil,
               let incoming = data.indexedDBJSON,
               incoming.utf8.count <= maxTotalBytes,
               largestIndexedDBRecordBytes(incoming)
                <= maxValueBytes {
                indexedDB = incoming
            }
            var deletedIndexedDB = Set(
                existing?.deletedIndexedDB ?? [])
                .union(data.deletedIndexedDB ?? [])
            if let backupDump = data.indexedDBJSON {
                // Records the backup holds again were
                // restored after deletion there, so their
                // tombstones lift. Every record in the
                // backup is "absent" from an empty dump.
                deletedIndexedDB.subtract(
                    indexedDBDeletions(
                        from: backupDump,
                        absentFrom: "{\"databases\":[]}"))
            }
            if let current = indexedDB {
                indexedDB = applyingIndexedDBDeletions(
                    deletedIndexedDB, to: current) ?? current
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
                epoch: epoch,
                deletedLocalKeys: deletedLocalKeys.isEmpty
                    ? nil : deletedLocalKeys.sorted(),
                deletedSessionKeys: deletedSessionKeys.isEmpty
                    ? nil : deletedSessionKeys.sorted(),
                deletedCookies: deletedCookies.isEmpty
                    ? nil : deletedCookies.sorted(),
                deletedIndexedDB: deletedIndexedDB.isEmpty
                    ? nil : Array(deletedIndexedDB)))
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
        let deletedLocalJSON = jsonLiteral(
            snapshot?.deletedLocalKeys ?? [])
        let deletedSessionJSON = jsonLiteral(
            snapshot?.deletedSessionKeys ?? [])
        let deletedCookiesJSON = jsonLiteral(
            (snapshot?.deletedCookies ?? []).map { identity in
                let parts = identity.split(
                    separator: "|", maxSplits: 1)
                return [
                    "name": parts.first.map(String.init) ?? "",
                    "path": parts.count > 1
                        ? String(parts[1]) : "/",
                ]
            })
        let deletedIndexedDBJSON = jsonLiteral(
            snapshot?.deletedIndexedDB ?? [])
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
          var heldDeletedLocal = \(deletedLocalJSON);
          var heldDeletedSession = \(deletedSessionJSON);
          var heldDeletedCookies = \(deletedCookiesJSON);
          var heldDeletedIndexedDB = \(deletedIndexedDBJSON);
          var bridgeID = Math.random().toString(36).slice(2)
            + Date.now().toString(36);
          // The app answers each capture with the held
          // version, so this page's next capture is not
          // treated as stale and merged with itself.
          window.__savedPageStorageAck = function(version, id) {
            if (id !== bridgeID) return;
            if (typeof version === 'number'
                && version > seedVersion) {
              seedVersion = version;
            }
          };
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
          // Tombstones first: a deleted key is removed
          // from this container and not seeded back, even
          // if the container still holds the old value.
          function applyDeleted(storage, held, deleted) {
            deleted.forEach(function(key) {
              delete held[key];
              if (storage) {
                try { rawRemove.call(storage, key); } catch (e) {}
              }
            });
          }
          applyDeleted(local, heldLocal, heldDeletedLocal);
          applyDeleted(session, heldSession, heldDeletedSession);
          // Seed before the page's own scripts read anything:
          // union-merge held entries with whatever this container
          // already has, so neither side's records disappear.
          seed(local, heldLocal);
          seed(session, heldSession);
          // Cookies: seed only names the page does not already
          // have, so a live newer value is never overwritten.
          try {
            heldDeletedCookies.forEach(function(cookie) {
              var text = cookie.name
                + '=; expires=Thu, 01 Jan 1970 00:00:00 GMT'
                + '; path=' + (cookie.path || '/');
              if (location.protocol === 'https:') {
                text += '; Secure';
              }
              document.cookie = text;
            });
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
          var restoredLocalKeys = [], restoredSessionKeys = [];
          var deletedIndexedDB = [], restoredIndexedDB = [];
          function addUnique(list, value) {
            if (list.indexOf(value) < 0) list.push(value);
          }
          function removeValue(list, value) {
            var index = list.indexOf(value);
            if (index >= 0) list.splice(index, 1);
          }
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
          // A preview payload (the synchronous snapshot)
          // must not mark session/cookies as posted: the
          // real capture that follows would then omit
          // them and the update would be lost.
          function payload(preview) {
            var body = {
              origin: location.origin,
              bridgeID: bridgeID,
              seedVersion: seedVersion,
              epoch: epoch,
              entries: snapshotOf(local),
              deletedKeys: deletedLocalKeys.slice(),
              deletedSessionKeys: deletedSessionKeys.slice(),
              restoredKeys: restoredLocalKeys.slice(),
              restoredSessionKeys: restoredSessionKeys.slice(),
              deletedIndexedDB: deletedIndexedDB.slice(),
              restoredIndexedDB: restoredIndexedDB.slice()
            };
            var sessionEntries = snapshotOf(session);
            var sessionText = JSON.stringify(sessionEntries);
            if (sessionText !== lastPostedSession) {
              body.sessionEntries = sessionEntries;
              if (!preview) lastPostedSession = sessionText;
            }
            var cookies = cookieSnapshot();
            var cookiesText = JSON.stringify(cookies);
            if (cookiesText !== lastPostedCookies) {
              body.cookies = cookies;
              if (!preview) lastPostedCookies = cookiesText;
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
          function clearPosted() {
            deletedLocalKeys = [];
            deletedSessionKeys = [];
            restoredLocalKeys = [];
            restoredSessionKeys = [];
            deletedIndexedDB = [];
            restoredIndexedDB = [];
          }
          function post() {
            timer = null;
            try {
              window.webkit.messageHandlers.\(messageHandlerName).postMessage(payload(false));
              dirty = false;
              indexedDBDirty = false;
            } catch (e) {}
            clearPosted();
          }
          function schedule() {
            dirty = true;
            if (timer !== null) clearTimeout(timer);
            timer = setTimeout(post, 250);
          }
          window.__savedPageStorageSnapshot = function(onlyIfChanged) {
            if (onlyIfChanged && !dirty && !indexedDBDirty) return null;
            return JSON.stringify(payload(true));
          };
          proto.setItem = function(key, value) {
            var result = rawSet.apply(this, arguments);
            if (this === local) {
              removeValue(deletedLocalKeys, String(key));
              if (heldDeletedLocal.indexOf(String(key)) >= 0) {
                addUnique(restoredLocalKeys, String(key));
              }
              schedule();
            }
            if (this === session) {
              removeValue(deletedSessionKeys, String(key));
              if (heldDeletedSession.indexOf(String(key)) >= 0) {
                addUnique(restoredSessionKeys, String(key));
              }
              schedule();
            }
            return result;
          };
          proto.removeItem = function(key) {
            var result = rawRemove.apply(this, arguments);
            if (this === local) {
              removeValue(restoredLocalKeys, String(key));
              addUnique(deletedLocalKeys, String(key));
              schedule();
            }
            if (this === session) {
              removeValue(restoredSessionKeys, String(key));
              addUnique(deletedSessionKeys, String(key));
              schedule();
            }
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
            if (this === local) {
              keys.forEach(function(key) {
                removeValue(restoredLocalKeys, key);
                addUnique(deletedLocalKeys, key);
              });
              schedule();
            }
            if (this === session) {
              keys.forEach(function(key) {
                removeValue(restoredSessionKeys, key);
                addUnique(deletedSessionKeys, key);
              });
              schedule();
            }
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
          function canonicalJSON(value) {
            if (Array.isArray(value)) {
              return '[' + value.map(canonicalJSON).join(',') + ']';
            }
            if (value && typeof value === 'object') {
              return '{' + Object.keys(value).sort().map(function(key) {
                return JSON.stringify(key) + ':'
                  + canonicalJSON(value[key]);
              }).join(',') + '}';
            }
            return JSON.stringify(value);
          }
          function indexedDBDeletionIdentity(entry) {
            var key = entry.clear ? 'clear'
              : (entry.keyJSON || canonicalJSON(entry.key));
            return entry.database + '\\u0001' + entry.store
              + '\\u0001' + key;
          }
          function addIndexedDBEntry(list, entry) {
            var identity = indexedDBDeletionIdentity(entry);
            var exists = list.some(function(item) {
              return indexedDBDeletionIdentity(item) === identity;
            });
            if (!exists) list.push(entry);
          }
          function removeIndexedDBEntry(list, entry) {
            var identity = indexedDBDeletionIdentity(entry);
            for (var i = list.length - 1; i >= 0; i--) {
              if (indexedDBDeletionIdentity(list[i]) === identity) {
                list.splice(i, 1);
              }
            }
          }
          function encodeKeySync(value) {
            if (typeof value === 'string') {
              return {t: 'string', v: value};
            }
            if (typeof value === 'number') {
              return {t: 'number', v: value};
            }
            if (value instanceof Date) {
              return {t: 'date', v: value.getTime()};
            }
            if (value instanceof ArrayBuffer) {
              return {t: 'buffer', v: bytesToBase64(value)};
            }
            if (Array.isArray(value)) {
              var items = value.map(encodeKeySync);
              if (items.indexOf(null) >= 0) return null;
              return {t: 'array', v: items};
            }
            return null;
          }
          function cachedIndexedDBDeletions(database, store, matches) {
            var entries = [];
            var text = cachedIndexedDB || heldIndexedDB;
            if (!text) return entries;
            try {
              var dump = JSON.parse(text);
              (dump.databases || []).forEach(function(db) {
                if (db.name !== database) return;
                (db.stores || []).forEach(function(item) {
                  if (item.name !== store) return;
                  (item.records || []).forEach(function(record) {
                    var key = decodeValue(record.key);
                    if (!matches || matches(key)) {
                      entries.push({
                        database: database, store: store,
                        key: record.key
                      });
                    }
                  });
                });
              });
            } catch (e) {}
            return entries;
          }
          function isHeldIndexedDBDeletion(entry) {
            var identity = indexedDBDeletionIdentity(entry);
            return heldDeletedIndexedDB.some(function(item) {
              return indexedDBDeletionIdentity(item) === identity;
            });
          }
          function applyHeldIndexedDBDeletions(knownNames) {
            if (!heldDeletedIndexedDB.length || !window.indexedDB) {
              return Promise.resolve();
            }
            var byDatabase = {};
            heldDeletedIndexedDB.forEach(function(entry) {
              if (!byDatabase[entry.database]) {
                byDatabase[entry.database] = [];
              }
              byDatabase[entry.database].push(entry);
            });
            var namesPromise;
            if (indexedDB.databases) {
              namesPromise = indexedDB.databases().then(function(list) {
                return list.map(function(item) { return item.name; });
              }).catch(function() { return knownNames; });
            } else {
              namesPromise = Promise.resolve(knownNames);
            }
            return namesPromise.then(function(existingNames) {
              var chain = Promise.resolve();
              Object.keys(byDatabase).forEach(function(name) {
                if (existingNames.indexOf(name) < 0) return;
                chain = chain.then(function() {
                  return openDatabase(name, null, null).then(function(db) {
                    var writes = [];
                    byDatabase[name].forEach(function(entry) {
                      if (!db.objectStoreNames.contains(entry.store)) {
                        return;
                      }
                      var tx = db.transaction(entry.store, 'readwrite');
                      var objectStore = tx.objectStore(entry.store);
                      try {
                        if (entry.clear) {
                          objectStore.clear();
                        } else if (entry.keyJSON) {
                          objectStore.delete(
                            decodeValue(JSON.parse(entry.keyJSON)));
                        }
                      } catch (e) {}
                      writes.push(new Promise(function(resolve) {
                        tx.oncomplete = resolve;
                        tx.onerror = resolve;
                        tx.onabort = resolve;
                      }));
                    });
                    return Promise.all(writes).then(function() {
                      db.close();
                    });
                  }).catch(function() {});
                });
              });
              return chain;
            });
          }
          function restoreIndexedDB() {
            if (!window.indexedDB) return Promise.resolve();
            var dump = null;
            if (heldIndexedDB) {
              try { dump = JSON.parse(heldIndexedDB); } catch (e) {}
            }
            if (!dump) {
              return applyHeldIndexedDBDeletions([]);
            }
            // Tombstoned records are neither restored
            // from the held dump nor left in the real
            // database.
            (dump.databases || []).forEach(function(database) {
              (database.stores || []).forEach(function(store) {
                store.records = (store.records || []).filter(
                  function(record) {
                    return !isHeldIndexedDBDeletion({
                      database: database.name,
                      store: store.name,
                      key: record.key
                    }) && !isHeldIndexedDBDeletion({
                      database: database.name,
                      store: store.name,
                      clear: true
                    });
                  });
              });
            });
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
            return chain.then(function() {
              return applyHeldIndexedDBDeletions(
                (dump.databases || []).map(function(database) {
                  return database.name;
                }));
            });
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
          function objectStoreKey(store, value, explicitKey) {
            if (explicitKey !== undefined) return explicitKey;
            if (!store.keyPath || !value
                || typeof value !== 'object') return undefined;
            if (Array.isArray(store.keyPath)) {
              return store.keyPath.map(function(path) {
                return objectStoreKey(
                  {keyPath: path}, value, undefined);
              });
            }
            var current = value;
            var parts = String(store.keyPath).split('.');
            for (var i = 0; i < parts.length; i++) {
              if (!current || typeof current !== 'object') {
                return undefined;
              }
              current = current[parts[i]];
            }
            return current;
          }
          try {
            if (window.IDBObjectStore) {
              ['put', 'add', 'delete', 'clear'].forEach(function(method) {
                var raw = IDBObjectStore.prototype[method];
                if (!raw) return;
                IDBObjectStore.prototype[method] = function() {
                  var database = this.transaction
                    && this.transaction.db
                    ? this.transaction.db.name : null;
                  var store = this.name;
                  var result = raw.apply(this, arguments);
                  try {
                    if (database && store) {
                      if (method === 'put' || method === 'add') {
                        var key = objectStoreKey(
                          this, arguments[0], arguments[1]);
                        var encoded = encodeKeySync(key);
                        if (encoded) {
                          var entry = {
                            database: database, store: store,
                            key: encoded
                          };
                          removeIndexedDBEntry(
                            deletedIndexedDB, entry);
                          if (isHeldIndexedDBDeletion(entry)) {
                            addIndexedDBEntry(
                              restoredIndexedDB, entry);
                          }
                        }
                        var clearEntry = {
                          database: database, store: store,
                          clear: true
                        };
                        removeIndexedDBEntry(
                          deletedIndexedDB, clearEntry);
                        if (isHeldIndexedDBDeletion(clearEntry)) {
                          addIndexedDBEntry(
                            restoredIndexedDB, clearEntry);
                        }
                      } else if (method === 'delete') {
                        var entries = [];
                        if (window.IDBKeyRange
                            && arguments[0] instanceof IDBKeyRange) {
                          var range = arguments[0];
                          entries = cachedIndexedDBDeletions(
                            database, store, function(key) {
                              try {
                                return range.includes(key);
                              } catch (e) { return false; }
                            });
                        } else {
                          var encodedKey = encodeKeySync(
                            arguments[0]);
                          if (encodedKey) {
                            entries = [{
                              database: database, store: store,
                              key: encodedKey
                            }];
                          }
                        }
                        entries.forEach(function(entry) {
                          removeIndexedDBEntry(
                            restoredIndexedDB, entry);
                          addIndexedDBEntry(
                            deletedIndexedDB, entry);
                        });
                      } else if (method === 'clear') {
                        cachedIndexedDBDeletions(
                          database, store, null
                        ).forEach(function(entry) {
                          removeIndexedDBEntry(
                            restoredIndexedDB, entry);
                          addIndexedDBEntry(
                            deletedIndexedDB, entry);
                        });
                        addIndexedDBEntry(deletedIndexedDB, {
                          database: database, store: store,
                          clear: true
                        });
                      }
                    }
                  } catch (e) {}
                  scheduleIndexedDBDump();
                  return result;
                };
              });
            }
          } catch (e) {}
          window.__savedPageStorageFlush = function() {
            return refreshIndexedDBCache().then(function() {
              var body = payload(false);
              dirty = false;
              indexedDBDirty = false;
              clearPosted();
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
        func strings(_ key: String) -> [String] {
            (object[key] as? [Any])?
                .compactMap { $0 as? String } ?? []
        }
        func indexedDBDeletions(
            _ key: String
        ) -> [SavedPageStorageStore.IndexedDBDeletion] {
            (object[key] as? [Any])?.compactMap { raw in
                guard let dict = raw as? [String: Any],
                      let database = dict["database"] as? String,
                      let store = dict["store"] as? String
                else { return nil }
                let clear = (dict["clear"] as? NSNumber)?
                    .boolValue ?? false
                var keyJSON: String? = nil
                if !clear, let key = dict["key"],
                   let data = try? JSONSerialization.data(
                    withJSONObject: key,
                    options: [.sortedKeys]) {
                    keyJSON = String(
                        data: data, encoding: .utf8)
                }
                guard clear || keyJSON != nil else { return nil }
                return SavedPageStorageStore.IndexedDBDeletion(
                    database: database, store: store,
                    keyJSON: keyJSON, clear: clear)
            } ?? []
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
                deletedLocalKeys: strings("deletedKeys"),
                deletedSessionKeys: strings("deletedSessionKeys"),
                restoredLocalKeys: strings("restoredKeys"),
                restoredSessionKeys: strings(
                    "restoredSessionKeys"),
                deletedIndexedDB: indexedDBDeletions(
                    "deletedIndexedDB"),
                restoredIndexedDB: indexedDBDeletions(
                    "restoredIndexedDB"),
                bridgeID: object["bridgeID"] as? String,
                seedVersion: (object["seedVersion"]
                    as? NSNumber)?.intValue ?? 0,
                epoch: (object["epoch"] as? NSNumber)?.intValue))
    }

    /// Advances the capturing page's seed version to
    /// the held version, in that page's frame only and
    /// only for the bridge instance that captured, so
    /// its next capture replaces instead of merging
    /// with its own previous one.
    static func acknowledge(
        _ result: SavedPageStorageStore.CaptureResult?,
        in webView: WKWebView?,
        frame: WKFrameInfo? = nil
    ) {
        guard let result, let bridgeID = result.bridgeID,
              let webView else { return }
        let script = "window.__savedPageStorageAck"
            + " && window.__savedPageStorageAck("
            + "\(result.version), \(jsonLiteral(bridgeID)))"
        webView.evaluateJavaScript(
            script, in: frame, in: .page,
            completionHandler: nil)
    }
}

/// WKUserContentController retains its message handlers; this proxy
/// keeps the WebPage (which owns the web view) out of a retain
/// cycle. The only touch back into the page is advancing the
/// capturing bridge's seed version.
final class SavedPageStorageMessageHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == SavedPageStorageBridge.messageHandlerName else { return }
        let result = SavedPageStorageBridge.handleCapture(message.body)
        SavedPageStorageBridge.acknowledge(
            result, in: message.webView,
            frame: message.frameInfo)
    }
}
