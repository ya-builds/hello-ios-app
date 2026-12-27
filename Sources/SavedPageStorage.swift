import Foundation
import WebKit

/// Keeps a copy of each origin's localStorage in the app's own
/// storage and hands it back to the page when it is shown.
///
/// Why: a page shown from its saved web archive does not reliably
/// share the live site's localStorage container, so records a site
/// keeps there (study-site history and the like) were invisible on
/// the saved page and edits made there did not survive. The bridge
/// seeds the held entries into localStorage before the page's own
/// scripts run (merging with whatever is already there, so neither
/// side loses records) and captures every later write back into
/// the app's copy. The same seeding/capture runs on the live page,
/// so the held copy stays in step with the online records and the
/// two sides cannot erase each other.
///
/// IndexedDB is not bridged: sites that dual-save to localStorage
/// and IndexedDB recover through the localStorage copy, which they
/// merge back into IndexedDB on the next live load.
enum SavedPageStorageStore {
    struct Snapshot: Codable {
        var origin: String
        var entries: [String: String]
        /// Bumped on every capture; a page reports the version it
        /// was seeded with so a capture from a stale page merges
        /// instead of replacing newer entries.
        var version: Int
        var updatedAt: Date
    }

    private static let lock = NSLock()
    /// localStorage itself is capped near 5 MB per origin; refuse
    /// anything far beyond that so a hostile page cannot fill the
    /// app's storage through the bridge.
    private static let maxTotalBytes = 8 * 1024 * 1024
    private static let maxValueBytes = 4 * 1024 * 1024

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

    private static var directory: URL? {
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

    /// Records a capture from a page.
    ///
    /// `entries` is the page's full localStorage after the write;
    /// `deletedKeys` are keys the page explicitly removed (or all
    /// keys for clear()). When the page was seeded with the current
    /// version, its snapshot already contains everything held, so
    /// it replaces the held copy and deletions/reset work as the
    /// site intends. When another page has captured since (stale
    /// seed), values are union-merged instead so concurrent edits
    /// cannot erase each other.
    static func capture(origin: String, entries: [String: String], deletedKeys: [String], seedVersion: Int) {
        let totalBytes = entries.values.reduce(0) { $0 + $1.utf8.count }
        guard totalBytes <= maxTotalBytes else { return }
        let filtered = entries.filter { $0.value.utf8.count <= maxValueBytes }
        lock.lock()
        defer { lock.unlock() }
        let existing = loadLocked(origin: origin)
        var merged: [String: String]
        if let existing, existing.version != seedVersion {
            merged = existing.entries
            for (key, value) in filtered {
                if let held = merged[key], held != value {
                    merged[key] = mergedValue(held: held, incoming: value)
                } else {
                    merged[key] = value
                }
            }
            for key in deletedKeys where filtered[key] == nil {
                // A stale page deleting a key another page has since
                // rewritten must not erase the newer value; only an
                // up-to-date page's deletions are honoured below.
                _ = key
            }
        } else {
            merged = filtered
        }
        if merged == existing?.entries { return }
        let snapshot = Snapshot(
            origin: origin,
            entries: merged,
            version: (existing?.version ?? 0) + 1,
            updatedAt: Date()
        )
        guard let fileURL = fileURL(forOrigin: origin),
              let directory = Self.directory,
              let data = try? JSONEncoder().encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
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

    /// All held entries by origin, for the combined backup so
    /// site records survive a device change too.
    static func exportAll() -> [String: [String: String]] {
        lock.lock()
        defer { lock.unlock() }
        guard let directory = Self.directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [:] }
        var result: [String: [String: String]] = [:]
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
                  !snapshot.entries.isEmpty else { continue }
            result[snapshot.origin] = snapshot.entries
        }
        return result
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

    /// Imports held entries from a backup under the records
    /// choice, exactly like the day records and cookies.
    static func importAll(
        _ imported: [String: [String: String]],
        mode: ImportMode
    ) {
        lock.lock()
        defer { lock.unlock() }
        let replace = mode == .replaceAll
        if replace, let directory = Self.directory {
            try? FileManager.default.removeItem(at: directory)
        }
        for (origin, entries) in imported {
            let totalBytes = entries.values.reduce(0) { $0 + $1.utf8.count }
            guard totalBytes <= maxTotalBytes else { continue }
            let filtered = entries.filter { $0.value.utf8.count <= maxValueBytes }
            let existing = replace ? nil : loadLocked(origin: origin)
            var merged = existing?.entries ?? [:]
            for (key, value) in filtered where merged[key] == nil {
                merged[key] = value
            }
            let snapshot = Snapshot(
                origin: origin,
                entries: merged,
                version: (existing?.version ?? 0) + 1,
                updatedAt: Date()
            )
            guard let fileURL = fileURL(forOrigin: origin),
                  let directory = Self.directory,
                  let data = try? JSONEncoder().encode(snapshot) else { continue }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    static func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        if let directory = Self.directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    static func totalBytes() -> Int64 {
        guard let directory = Self.directory,
              let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true {
                total += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }
}

/// Builds the document-start script that seeds held entries and
/// captures writes for one origin. Installed before every load
/// (live or saved page) so the seed matches the page being shown.
enum SavedPageStorageBridge {
    static let messageHandlerName = "savedPageStorage"

    static func userScript(forOrigin origin: String) -> WKUserScript {
        let snapshot = SavedPageStorageStore.load(origin: origin)
        let entriesJSON = jsonLiteral(snapshot?.entries ?? [:])
        let originJSON = jsonLiteral(origin)
        let seedVersion = snapshot?.version ?? 0
        let source = """
        (function() {
          if (window.__savedPageStorageBridge) return;
          window.__savedPageStorageBridge = true;
          var expectedOrigin = \(originJSON);
          if (location.origin !== expectedOrigin) return;
          var seedVersion = \(seedVersion);
          var held = \(entriesJSON);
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
          var storage;
          try { storage = window.localStorage; } catch (e) { return; }
          if (!storage) return;
          var proto = Object.getPrototypeOf(storage);
          var rawSet = proto.setItem, rawRemove = proto.removeItem, rawClear = proto.clear;
          // Seed before the page's own scripts read anything:
          // union-merge held entries with whatever this container
          // already has, so neither side's records disappear.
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
          var deletedKeys = [];
          var timer = null;
          // True while a captured write has not been posted
          // yet (the initial seeded-state capture included).
          var dirty = false;
          function snapshot() {
            var entries = {};
            try {
              for (var i = 0; i < storage.length; i++) {
                var key = storage.key(i);
                if (key !== null) entries[key] = storage.getItem(key);
              }
            } catch (e) {}
            return entries;
          }
          function post() {
            timer = null;
            try {
              window.webkit.messageHandlers.\(messageHandlerName).postMessage({
                origin: location.origin,
                seedVersion: seedVersion,
                entries: snapshot(),
                deletedKeys: deletedKeys
              });
              dirty = false;
            } catch (e) {}
            deletedKeys = [];
          }
          function schedule() {
            dirty = true;
            if (timer !== null) clearTimeout(timer);
            timer = setTimeout(post, 250);
          }
          window.__savedPageStorageSnapshot = function(onlyIfChanged) {
            // Backgrounding asks only for unposted changes;
            // the visibilitychange/pagehide post above still
            // sends the full state as the safety net.
            if (onlyIfChanged && !dirty) return null;
            return JSON.stringify({
              origin: location.origin,
              seedVersion: seedVersion,
              entries: snapshot(),
              deletedKeys: deletedKeys
            });
          };
          proto.setItem = function(key, value) {
            var result = rawSet.apply(this, arguments);
            if (this === storage) schedule();
            return result;
          };
          proto.removeItem = function(key) {
            var result = rawRemove.apply(this, arguments);
            if (this === storage) { deletedKeys.push(String(key)); schedule(); }
            return result;
          };
          proto.clear = function() {
            var keys = [];
            if (this === storage) {
              try {
                for (var i = 0; i < storage.length; i++) {
                  var key = storage.key(i);
                  if (key !== null) keys.push(key);
                }
              } catch (e) {}
            }
            var result = rawClear.apply(this, arguments);
            if (this === storage) { deletedKeys = deletedKeys.concat(keys); schedule(); }
            return result;
          };
          // Capture the seeded/merged state once the page settles,
          // so records that only existed on this side are held too.
          if (document.readyState === 'complete') { schedule(); }
          else { window.addEventListener('load', schedule); }
          document.addEventListener('visibilitychange', function() {
            if (document.visibilityState === 'hidden') post();
          });
          window.addEventListener('pagehide', post);
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    private static func jsonLiteral<T: Encodable>(_ value: T) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else { return "null" }
        return text
    }

    /// Parses a capture payload from the script message handler or
    /// from evaluating `__savedPageStorageSnapshot()`.
    static func handleCapture(_ body: Any) {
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
              let origin = object["origin"] as? String,
              let rawEntries = object["entries"] as? [String: Any] else { return }
        var entries: [String: String] = [:]
        for (key, value) in rawEntries {
            if let text = value as? String { entries[key] = text }
        }
        let deletedKeys = (object["deletedKeys"] as? [Any])?.compactMap { $0 as? String } ?? []
        let seedVersion = (object["seedVersion"] as? NSNumber)?.intValue ?? 0
        SavedPageStorageStore.capture(
            origin: origin,
            entries: entries,
            deletedKeys: deletedKeys,
            seedVersion: seedVersion
        )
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
