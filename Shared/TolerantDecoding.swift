import Foundation

/// Collects the labels of fields that were missing or unreadable
/// during a tolerant decode, so a backup import can tell the user
/// which items fell back to their initial values instead of
/// silently dropping everything. Put one collector in the
/// decoder's `userInfo` under `.decodeIssues` before decoding:
///
///     let collector = DecodeIssueCollector()
///     let decoder = JSONDecoder()
///     decoder.userInfo[.decodeIssues] = collector
///     let value = try decoder.decode(SomeType.self, from: data)
///     // collector.missing / collector.unreadable
///
/// Decoding without a collector in `userInfo` still works the
/// same way, just without recording (the ordinary on-device loads
/// rely on that: a broken field falls back to its initial value
/// and the rest keeps loading).
final class DecodeIssueCollector: @unchecked Sendable {
    /// Labels of fields whose key was absent.
    var missing: [String] = []
    /// Labels of fields whose value was present but could not be
    /// read (null for a non-optional field, a different type, an
    /// unknown enum case, a broken array element, ...).
    var unreadable: [String] = []

    init() {
        // `KeyedDecodingContainer` cannot see the decoder's
        // `userInfo`, so the tolerant helpers below recover the
        // collector by probing a present value (whose sub-decoder
        // does carry the `userInfo`). An object with no keys at
        // all has nothing to probe, so creation also registers
        // the collector as this thread's current one as a
        // fallback for that case. Decoding is synchronous, and
        // the probe always wins when a value is present, so a
        // stale registration never records into the wrong
        // collector for a decode that has keys to probe.
        DecodeIssueThreadLocal.current = self
    }

    func recordMissing(_ label: String) {
        if !missing.contains(label) {
            missing.append(label)
        }
    }

    func recordUnreadable(_ label: String) {
        if !unreadable.contains(label) {
            unreadable.append(label)
        }
    }
}

extension CodingUserInfoKey {
    static let decodeIssues = CodingUserInfoKey(
        rawValue: "mainichiChotto.decodeIssues")!
    /// Set (to true) only while decoding a backup file for
    /// restore. A field missing there returns to the new
    /// initial value, while the same field missing from an
    /// on-device snapshot of an existing install keeps the
    /// old meaning. PhoneWidgetDefaults is the one type
    /// decoded in both places.
    static let backupRestoreInitialValues = CodingUserInfoKey(
        rawValue: "mainichiChotto.backupRestoreInitialValues")!
}

extension Decoder {
    /// The collector recording this decode, if the caller put one
    /// in `userInfo`. Reading it also registers it as the current
    /// thread's collector (see `DecodeIssueCollector.init`), so
    /// an `init(from:)` that touches `decoder.decodeIssues`
    /// before decoding its fields makes recording exact even for
    /// an empty object.
    var decodeIssues: DecodeIssueCollector? {
        let collector = userInfo[.decodeIssues] as? DecodeIssueCollector
        if let collector {
            DecodeIssueThreadLocal.current = collector
        }
        return collector
    }
}

/// Thread-local fallback registration of the most recently
/// created / observed collector. Held weakly so a finished
/// import's collector is not kept alive by the registration.
private enum DecodeIssueThreadLocal {
    private static let key = "mainichiChotto.decodeIssues.current"

    private final class WeakBox: NSObject {
        weak var collector: DecodeIssueCollector?
        init(_ collector: DecodeIssueCollector?) {
            self.collector = collector
        }
    }

    static var current: DecodeIssueCollector? {
        get {
            let box = Thread.current.threadDictionary
                .object(forKey: key as NSString) as? WeakBox
            return box?.collector
        }
        set {
            let dictionary = Thread.current.threadDictionary
            if let newValue {
                dictionary.setObject(WeakBox(newValue),
                                     forKey: key as NSString)
            } else {
                dictionary.removeObject(forKey: key as NSString)
            }
        }
    }
}

/// Decodes nothing; its only job is to read the collector out of
/// the sub-decoder for one present value, which is the one place
/// a keyed container's decode can still reach `userInfo`.
private struct DecodeIssueProbe: Decodable {
    var collector: DecodeIssueCollector?

    init(from decoder: Decoder) throws {
        collector = decoder.decodeIssues
    }
}

/// Decodes nothing and ignores the value, used to step over one
/// unreadable array element so later elements still decode.
private struct DecodeIssueSkipValue: Decodable {
    init(from decoder: Decoder) throws {}
}

/// Coding key for dictionaries with arbitrary string keys.
private struct DecodeIssueDynamicKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

extension KeyedDecodingContainer {
    /// The collector for this decode, recovered by probing a
    /// present value's sub-decoder. Probing also registers the
    /// collector as the thread's current one, so nested decodes
    /// of empty objects (nothing to probe) still record. When a
    /// probed value proves this decode has no collector, any
    /// stale registration is cleared and nothing is recorded.
    /// Only when nothing can be probed (an empty object, or only
    /// null values) does the thread-local fallback apply.
    private func decodeIssueCollector(
        forKey key: Key
    ) -> DecodeIssueCollector? {
        var candidates: [Key] = []
        if contains(key) {
            candidates.append(key)
        }
        for other in allKeys
        where !(other.stringValue == key.stringValue
                && other.intValue == key.intValue) {
            candidates.append(other)
        }
        for candidate in candidates {
            // A null value cannot be probed (decoding a
            // non-optional type from null throws before the
            // probe's init runs), so skip it and try another key.
            if (try? decodeNil(forKey: candidate)) == true {
                continue
            }
            if let probe = try? decode(DecodeIssueProbe.self,
                                       forKey: candidate) {
                if probe.collector == nil {
                    DecodeIssueThreadLocal.current = nil
                }
                return probe.collector
            }
        }
        return DecodeIssueThreadLocal.current
    }

    /// Decodes one field, falling back to `defaultValue` for
    /// that field only: a missing key records `label` as
    /// missing, and a null / mistyped / unknown-enum value
    /// records it as unreadable. A nested value whose own
    /// fields decode tolerantly succeeds with those fields'
    /// fallbacks instead of failing here.
    func tolerant<T: Decodable>(
        _ type: T.Type,
        forKey key: Key,
        default defaultValue: @autoclosure () -> T,
        label: String
    ) -> T {
        let collector = decodeIssueCollector(forKey: key)
        guard contains(key) else {
            collector?.recordMissing(label)
            return defaultValue()
        }
        if (try? decodeNil(forKey: key)) == true {
            collector?.recordUnreadable(label)
            return defaultValue()
        }
        do {
            return try decode(T.self, forKey: key)
        } catch {
            collector?.recordUnreadable(label)
            return defaultValue()
        }
    }

    /// Decodes one optional field. A missing key or an explicit
    /// null is a legitimate nil (recorded as missing only when
    /// `recordMissing` is set and the key is absent); a mistyped
    /// value records `label` as unreadable and becomes nil.
    func tolerantOptional<T: Decodable>(
        _ type: T.Type,
        forKey key: Key,
        label: String,
        recordMissing: Bool = false
    ) -> T? {
        let collector = decodeIssueCollector(forKey: key)
        guard contains(key) else {
            if recordMissing {
                collector?.recordMissing(label)
            }
            return nil
        }
        if (try? decodeNil(forKey: key)) == true {
            return nil
        }
        do {
            return try decode(T.self, forKey: key)
        } catch {
            collector?.recordUnreadable(label)
            return nil
        }
    }

    /// Decodes one integer field that must lie in `range`.
    /// A value outside the range is not moved to a nearby
    /// value: that field alone falls back to `defaultValue`
    /// (its initial value) and `label` is recorded as
    /// unreadable, like a mistyped field, while every other
    /// field still restores.
    func tolerantInt(
        forKey key: Key,
        default defaultValue: Int,
        label: String,
        range: ClosedRange<Int>
    ) -> Int {
        let value = tolerant(
            Int.self, forKey: key, default: defaultValue,
            label: label)
        guard range.contains(value) else {
            decodeIssueCollector(forKey: key)?
                .recordUnreadable(label)
            return defaultValue
        }
        return value
    }

    /// Optional variant of `tolerantInt`: an out-of-range
    /// value drops that field alone (nil) and records
    /// `label` as unreadable instead of being clamped.
    func tolerantOptionalInt(
        forKey key: Key,
        label: String,
        range: ClosedRange<Int>
    ) -> Int? {
        guard let value = tolerantOptional(
            Int.self, forKey: key, label: label) else {
            return nil
        }
        guard range.contains(value) else {
            decodeIssueCollector(forKey: key)?
                .recordUnreadable(label)
            return nil
        }
        return value
    }

    /// Decodes an integer array field, dropping only the
    /// elements outside `range` (for example weekday 8) and
    /// recording `label` as unreadable when any were dropped.
    /// The remaining elements restore as written.
    func tolerantIntArray(
        forKey key: Key,
        label: String,
        range: ClosedRange<Int>
    ) -> [Int] {
        let values = tolerantArray(
            Int.self, forKey: key, label: label)
        let kept = values.filter { range.contains($0) }
        if kept.count != values.count {
            decodeIssueCollector(forKey: key)?
                .recordUnreadable(label)
        }
        return kept
    }

    /// Optional variant of `tolerantIntArray`: a missing key
    /// stays nil (distinct from a written empty array).
    func tolerantOptionalIntArray(
        forKey key: Key,
        label: String,
        range: ClosedRange<Int>
    ) -> [Int]? {
        guard let values = tolerantOptionalArray(
            Int.self, forKey: key, label: label) else {
            return nil
        }
        let kept = values.filter { range.contains($0) }
        if kept.count != values.count {
            decodeIssueCollector(forKey: key)?
                .recordUnreadable(label)
        }
        return kept
    }

    /// Decodes an array field element by element: unreadable
    /// elements are dropped (recording `label` as unreadable
    /// once) and later elements still decode. An element that
    /// is an object with missing fields decodes through its own
    /// tolerant fields instead of being dropped. A missing key
    /// records `label` as missing; a null or non-array value
    /// records it as unreadable. Both give an empty array.
    func tolerantArray<T: Decodable>(
        _ type: T.Type,
        forKey key: Key,
        label: String
    ) -> [T] {
        let collector = decodeIssueCollector(forKey: key)
        guard contains(key) else {
            collector?.recordMissing(label)
            return []
        }
        guard let elements = tolerantElements(
            T.self, forKey: key, label: label, collector: collector
        ) else {
            collector?.recordUnreadable(label)
            return []
        }
        return elements
    }

    /// Optional variant of `tolerantArray`: a missing key or an
    /// explicit null is nil (recorded as missing only when
    /// `recordMissing` is set and the key is absent), a
    /// non-array value records `label` as unreadable and is
    /// nil, and unreadable elements are dropped from the array.
    func tolerantOptionalArray<T: Decodable>(
        _ type: T.Type,
        forKey key: Key,
        label: String,
        recordMissing: Bool = false
    ) -> [T]? {
        let collector = decodeIssueCollector(forKey: key)
        guard contains(key) else {
            if recordMissing {
                collector?.recordMissing(label)
            }
            return nil
        }
        if (try? decodeNil(forKey: key)) == true {
            return nil
        }
        guard let elements = tolerantElements(
            T.self, forKey: key, label: label, collector: collector
        ) else {
            collector?.recordUnreadable(label)
            return nil
        }
        return elements
    }

    /// Decodes a `[String: V]` field entry by entry: entries
    /// whose value cannot be read are dropped (recording
    /// `label` as unreadable once) and the rest still decode.
    /// A missing key records `label` as missing; a null or
    /// non-object value records it as unreadable. Both give an
    /// empty dictionary.
    func tolerantDictionary<V: Decodable>(
        _ type: V.Type,
        forKey key: Key,
        label: String
    ) -> [String: V] {
        let collector = decodeIssueCollector(forKey: key)
        guard contains(key) else {
            collector?.recordMissing(label)
            return [:]
        }
        guard let entries = tolerantEntries(
            V.self, forKey: key, label: label, collector: collector
        ) else {
            collector?.recordUnreadable(label)
            return [:]
        }
        return entries
    }

    /// Optional variant of `tolerantDictionary`: a missing key
    /// or an explicit null is nil (recorded as missing only
    /// when `recordMissing` is set and the key is absent), a
    /// non-object value records `label` as unreadable and is
    /// nil, and unreadable entries are dropped.
    func tolerantOptionalDictionary<V: Decodable>(
        _ type: V.Type,
        forKey key: Key,
        label: String,
        recordMissing: Bool = false
    ) -> [String: V]? {
        let collector = decodeIssueCollector(forKey: key)
        guard contains(key) else {
            if recordMissing {
                collector?.recordMissing(label)
            }
            return nil
        }
        if (try? decodeNil(forKey: key)) == true {
            return nil
        }
        guard let entries = tolerantEntries(
            V.self, forKey: key, label: label, collector: collector
        ) else {
            collector?.recordUnreadable(label)
            return nil
        }
        return entries
    }

    /// Element-by-element array decode. Returns nil when the
    /// value is null or not an array at all; the caller decides
    /// how to record that. A failed element decode does not
    /// advance the unkeyed container (Foundation behaviour), so
    /// the element is stepped over explicitly — `decodeNil`
    /// for a null element, an ignoring decode otherwise — and
    /// decoding continues with the next element. If a decoder
    /// did advance on failure, the index check avoids skipping
    /// a good element.
    private func tolerantElements<T: Decodable>(
        _ type: T.Type,
        forKey key: Key,
        label: String,
        collector: DecodeIssueCollector?
    ) -> [T]? {
        if (try? decodeNil(forKey: key)) == true {
            return nil
        }
        guard var unkeyed = try? nestedUnkeyedContainer(
            forKey: key) else {
            return nil
        }
        var result: [T] = []
        var hadUnreadable = false
        while !unkeyed.isAtEnd {
            let indexBefore = unkeyed.currentIndex
            do {
                result.append(try unkeyed.decode(T.self))
            } catch {
                hadUnreadable = true
                if unkeyed.currentIndex == indexBefore {
                    if (try? unkeyed.decodeNil()) != true {
                        _ = try? unkeyed.decode(
                            DecodeIssueSkipValue.self)
                    }
                    if unkeyed.currentIndex == indexBefore {
                        // Cannot step over this element; stop
                        // rather than loop forever. The elements
                        // decoded so far are kept.
                        break
                    }
                }
            }
        }
        if hadUnreadable {
            collector?.recordUnreadable(label)
        }
        return result
    }

    /// Entry-by-entry dictionary decode. Returns nil when the
    /// value is null or not an object at all; the caller
    /// decides how to record that.
    private func tolerantEntries<V: Decodable>(
        _ type: V.Type,
        forKey key: Key,
        label: String,
        collector: DecodeIssueCollector?
    ) -> [String: V]? {
        if (try? decodeNil(forKey: key)) == true {
            return nil
        }
        guard let nested = try? nestedContainer(
            keyedBy: DecodeIssueDynamicKey.self, forKey: key
        ) else {
            return nil
        }
        var result: [String: V] = [:]
        var hadUnreadable = false
        for entryKey in nested.allKeys {
            do {
                result[entryKey.stringValue] = try nested.decode(
                    V.self, forKey: entryKey)
            } catch {
                hadUnreadable = true
            }
        }
        if hadUnreadable {
            collector?.recordUnreadable(label)
        }
        return result
    }
}
