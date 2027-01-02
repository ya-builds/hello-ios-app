import Compression
import Foundation

/// The saved-page catalogue written inside every backup ZIP
/// as `manifest.json`, next to `backup.json` (the combined
/// backup JSON itself) and, when saved pages are included,
/// one web archive per page under `saved-pages/`.
///
/// Whether a backup carries saved pages is decided by this
/// catalogue alone, never by the file name: a backup without
/// saved pages still has a catalogue, with
/// `includesSavedPages` false and no pages. A ZIP without a
/// catalogue, with an unknown format, or with entries the
/// catalogue does not list is not a backup of this app and
/// is rejected on restore.
struct SavedPageBackupManifest: Codable {
    static let formatName = "mainichi-chotto-saved-pages"
    /// Version 2 carries kept novel images as their
    /// own entries beside the extracted text.
    /// Version 1 backups (images embedded in the
    /// text record) still read; an older app does
    /// not read version 2, which is accepted.
    static let currentVersion = 2
    static let readableVersions: Set<Int> = [1, 2]
    static let backupEntryName = "backup.json"
    static let manifestEntryName = "manifest.json"

    var format: String
    var version: Int
    var createdAt: Date
    /// App version/build that wrote the backup, for reference
    /// only. Optional so older manifests still decode; restore
    /// never judges or displays by these.
    var appVersion: String?
    var appBuild: String?
    var includesSavedPages: Bool
    var pages: [Page]
    /// Pages still waiting to be saved (保存待ち) when the
    /// backup was made: the URL to fetch, the fetch
    /// condition kept with it, and how many attempts have
    /// failed. This travels in every ZIP backup, whether
    /// or not saved-page bodies are included, because the
    /// catalogue itself is in every ZIP. Optional so
    /// backups written before 保存待ち existed still
    /// decode; nil means the backup never recorded it
    /// (restore then leaves the current queue alone),
    /// while an empty array means it was recorded and
    /// nothing was waiting.
    var pendingSavedPages: [PendingSavedPage]? = nil
    /// Fetched pages still waiting for text
    /// extraction, and extraction failures with
    /// the settings that produced them. Like
    /// 保存待ち, these travel in every ZIP backup;
    /// optional so older backups decode, nil means
    /// unrecorded (restore leaves current records
    /// alone), empty means recorded and none.
    /// Update-check jobs do not travel: their
    /// fetched archive is staged in a file outside
    /// the backup, so the next update after a
    /// restore fetches again.
    var novelExtractionJobs: [NovelExtractionJob]? = nil
    var novelExtractionFailures:
        [NovelExtractionFailure]? = nil

    struct NovelExtractionJob: Codable, Equatable {
        var siteID: UUID? = nil
        var siteTitle: String? = nil
        var siteURLString: String? = nil
        var pageURLString: String
        var normalizedURL: String
        var priorityRawValue: Int = 1
        var sequence: Int64 = 0
        var queuedAt: Date? = nil
        var forceRetry: Bool = false
        var archiveFingerprint:
            PageArchiveStore.ContentFingerprint? = nil
        var itemOverride: LinkItem? = nil
    }

    struct NovelExtractionFailure:
        Codable, Equatable {
        var siteID: UUID? = nil
        var siteTitle: String? = nil
        var siteURLString: String? = nil
        var pageURLString: String
        var normalizedURL: String
        var signature:
            NovelExtractionSettingsSignature
        var failedAt: Date
    }

    /// One 保存待ち entry as a backup carries it. The
    /// live queue's own record type belongs to the
    /// pending store; this is only the backup form, so
    /// the two can change independently as long as the
    /// store converts to and from this shape.
    struct PendingSavedPage: Codable, Equatable {
        /// Site the page was queued for, mapped on
        /// restore by this ID first and by
        /// `siteURLString` second, like `Page`. Nil when
        /// the queue entry is not tied to a registration.
        var siteID: UUID? = nil
        var siteTitle: String? = nil
        var siteURLString: String? = nil
        var pageURLString: String
        /// `PageArchiveStore.normalizedPageKey` of the
        /// page URL; the identity a restore merges by.
        var normalizedURL: String
        /// Fetch condition kept with the entry, as the
        /// raw value of the site's 取得条件 at queue
        /// time. Nil means no condition was kept (the
        /// restored entry follows the site's current
        /// condition, exactly as a fresh queue entry
        /// without one does).
        var checkTimingRawValue: String? = nil
        /// Update-check validators kept with the entry,
        /// when it has any.
        var etag: String? = nil
        var lastModified: String? = nil
        /// Failed save attempts so far. Kept across a
        /// restore so the お掃除確認 threshold (3 or
        /// more failures) is not reset by moving device.
        var failureCount: Int = 0
        var queuedAt: Date? = nil
        var lastAttemptAt: Date? = nil
    }

    struct Page: Codable {
        /// Site the page belonged to when the backup was
        /// made. Restore maps it to the restored site by
        /// this ID first and by `siteURLString` second, so
        /// a site whose ID changed still gets its pages.
        var siteID: UUID
        var siteTitle: String?
        /// Registered URL of the site, for the mapping
        /// above. Nil when the page's site no longer
        /// existed when the backup was made.
        var siteURLString: String?
        var pageURLString: String
        var normalizedURL: String
        /// Entry name inside the ZIP. Several pages with
        /// the same `normalizedURL` (the same page held
        /// through more than one registration) share one
        /// entry: they carry the same `archivePath`,
        /// `fileName` and `byteCount`, and the archive
        /// body is stored once. Older backups instead
        /// carry one entry per registration
        /// (`saved-pages/<siteID>/...`); both forms read
        /// the same way, page by page.
        var archivePath: String
        /// Archive file name inside the app's saved-page
        /// storage (the last component of `archivePath`).
        var fileName: String
        var savedAt: Date
        var firstSavedAt: Date
        var etag: String?
        var lastModified: String?
        var byteCount: Int64
        /// False for a text-only novel page whose page
        /// data was discarded after body-text
        /// extraction: no archive entry is stored and
        /// `byteCount` is 0. Nil in older backups,
        /// where the archive is always present.
        var hasArchive: Bool? = nil
        /// Extracted novel body text entry, shared
        /// between registrations of the same page
        /// exactly like `archivePath`. Nil when the
        /// page has no extraction.
        var novelTextPath: String? = nil
        var novelTextByteCount: Int64? = nil
        /// Kept image files of the page's text-data
        /// folder, shared between registrations of
        /// the same page like `novelTextPath`. Nil in
        /// version 1 backups, where the images are
        /// embedded in the text record itself.
        var novelImages: [NovelImage]? = nil
        /// Title and previous/next URLs recorded at
        /// save time, restored with the page.
        var novelTitle: String? = nil
        var novelChapterHeading: String? = nil
        var novelPreviousURLString: String? = nil
        var novelNextURLString: String? = nil
        /// The address this page was fetched from on
        /// the http site, recorded page by page beside
        /// the saved page. Nil in backups written
        /// before the record existed (and until the
        /// backup writer fills it in); restore then
        /// takes `pageURLString` as the fetched-from
        /// address, which is what every current save
        /// records.
        var sourceURLString: String? = nil
        /// Size/hash records of the page HTML and
        /// the extracted novel text, as calculated
        /// when each was saved. The unified novel
        /// update compares against these instead of
        /// hashing the previous files again. Nil in
        /// backups written before the records
        /// existed; the first unified check after
        /// such a restore calculates and stores
        /// them once.
        var htmlFingerprint:
            PageArchiveStore.ContentFingerprint? = nil
        var novelTextFingerprint:
            PageArchiveStore.ContentFingerprint? = nil
        /// The registered domain whose shared
        /// parts this page's script and CSS were
        /// saved into, when the page was lightened
        /// at save time. The shared parts
        /// themselves never travel in a backup;
        /// only this record does, so a restored
        /// page takes the domain's parts back
        /// once they stand again. Nil in backups
        /// written before lightening existed, and
        /// for pages saved whole. The manifest
        /// version is not raised for this field:
        /// an older app still reads the backup,
        /// and shows a lightened page without
        /// script or CSS.
        var sharedPartsDomain: String? = nil
    }

    /// One kept novel image in a backup: its img
    /// name inside the page's text-data folder and
    /// its entry name inside the ZIP.
    struct NovelImage: Codable {
        var fileName: String
        var path: String
        var byteCount: Int64
    }
}

/// How a backup's 保存待ち meets the queue already on
/// this device, following the same rule as the other
/// add-only restores: what is already held is never
/// overwritten, only what is missing is added. Identity
/// is the normalized page URL, because the same page
/// queued through two registrations is one 保存待ち
/// under saved-page sharing. A replace restore does not
/// use this: it takes the backup's list as written
/// (when the backup recorded one at all).
enum PendingSavedPageBackupMerge {
    static func addingMissing(
        current: [SavedPageBackupManifest.PendingSavedPage],
        restored: [SavedPageBackupManifest.PendingSavedPage]
    ) -> [SavedPageBackupManifest.PendingSavedPage] {
        var seen = Set(current.map(\.normalizedURL))
        var merged = current
        for entry in restored
        where seen.insert(entry.normalizedURL).inserted {
            merged.append(entry)
        }
        return merged
    }
}

enum BackupZipError: LocalizedError {
    case invalidArchive
    case unsupportedArchive
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .invalidArchive, .unsupportedArchive:
            return "バックアップファイルを読み取れませんでした。"
        case .writeFailed:
            return "バックアップファイルを作成できませんでした。"
        }
    }
}

/// Minimal ZIP writer / reader on Foundation and the
/// Compression framework only, so backups need no external
/// dependency. Entries are deflated (method 8) when that is
/// smaller and stored (method 0) otherwise; reading accepts
/// both. Everything streams in chunks: a saved page is
/// never loaded into memory whole, on either side. ZIP64
/// records are written and read when a size, offset or the
/// entry count needs them.
enum BackupZipArchive {
    enum Source {
        case data(Data)
        case file(URL)
    }

    struct EntryInput {
        var name: String
        var source: Source
    }

    private static let chunkSize = 256 * 1024

    // MARK: CRC-32

    private static let crcTable: [UInt32] = (0...255).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 {
            crc = crc & 1 == 1
                ? 0xEDB88320 ^ (crc >> 1) : crc >> 1
        }
        return crc
    }

    fileprivate struct CRC32 {
        private var value: UInt32 = 0xFFFFFFFF
        var final: UInt32 { value ^ 0xFFFFFFFF }
        mutating func update(_ data: Data) {
            for byte in data {
                value = BackupZipArchive.crcTable[
                    Int((value ^ UInt32(byte)) & 0xFF)]
                    ^ (value >> 8)
            }
        }
    }

    // MARK: Streaming transform (deflate / inflate / copy)

    /// Reads chunks until nil, writes transformed chunks,
    /// and reports byte counts and CRCs on both sides.
    fileprivate final class Transformer {
        var readChunk: () throws -> Data?
        var writeChunk: (Data) throws -> Void
        private(set) var inputCount: UInt64 = 0
        private(set) var outputCount: UInt64 = 0
        private var inputCRC = CRC32()
        private var outputCRC = CRC32()
        var inputCRCValue: UInt32 { inputCRC.final }
        var outputCRCValue: UInt32 { outputCRC.final }

        init(readChunk: @escaping () throws -> Data?,
             writeChunk: @escaping (Data) throws -> Void) {
            self.readChunk = readChunk
            self.writeChunk = writeChunk
        }

        private func emit(_ data: Data) throws {
            guard !data.isEmpty else { return }
            outputCount += UInt64(data.count)
            outputCRC.update(data)
            try writeChunk(data)
        }

        func copyStored() throws {
            while let chunk = try readChunk(), !chunk.isEmpty {
                inputCount += UInt64(chunk.count)
                inputCRC.update(chunk)
                try emit(chunk)
            }
        }

        func transform(
            operation: compression_stream_operation
        ) throws {
            var stream = compression_stream(
                dst_ptr: UnsafeMutablePointer<UInt8>(
                    bitPattern: 1)!,
                dst_size: 0,
                src_ptr: UnsafePointer<UInt8>(
                    bitPattern: 1)!,
                src_size: 0, state: nil)
            guard compression_stream_init(
                &stream, operation, COMPRESSION_ZLIB)
                == COMPRESSION_STATUS_OK else {
                throw BackupZipError.writeFailed
            }
            defer { compression_stream_destroy(&stream) }

            var outBuffer = [UInt8](
                repeating: 0, count: BackupZipArchive.chunkSize)
            var nextChunk = try readChunk()
            var ended = false
            while true {
                let chunk = nextChunk ?? Data()
                // Read ahead so the final chunk is fed with
                // FINALIZE. Readers keep returning nil at
                // end of input.
                nextChunk = try readChunk()
                if nextChunk?.isEmpty == true {
                    nextChunk = nil
                }
                let isLast = nextChunk == nil
                inputCount += UInt64(chunk.count)
                inputCRC.update(chunk)
                try chunk.withUnsafeBytes { raw in
                    if let baseAddress = raw.baseAddress {
                        stream.src_ptr = baseAddress
                            .assumingMemoryBound(to: UInt8.self)
                    } else {
                        stream.src_ptr = UnsafePointer<UInt8>(
                            bitPattern: 1)!
                    }
                    stream.src_size = chunk.count
                    while true {
                        var status = COMPRESSION_STATUS_ERROR
                        var produced = 0
                        let srcBefore = stream.src_size
                        try outBuffer
                            .withUnsafeMutableBufferPointer { buf in
                                stream.dst_ptr = buf.baseAddress!
                                stream.dst_size = buf.count
                                status = compression_stream_process(
                                    &stream,
                                    isLast
                                        ? Int32(
                                            COMPRESSION_STREAM_FINALIZE
                                                .rawValue)
                                        : 0)
                                produced = buf.count
                                    - stream.dst_size
                                if produced > 0 {
                                    try emit(Data(
                                        bytes: buf.baseAddress!,
                                        count: produced))
                                }
                            }
                        if status == COMPRESSION_STATUS_END {
                            guard stream.src_size == 0 else {
                                throw BackupZipError
                                    .invalidArchive
                            }
                            ended = true
                            break
                        }
                        guard status == COMPRESSION_STATUS_OK
                        else {
                            throw BackupZipError.invalidArchive
                        }
                        if stream.src_size == 0, !isLast {
                            break
                        }
                        // Final chunk but the stream has not
                        // ended: keep draining the output.
                        // No progress at all means the input
                        // was truncated (inflate) or the
                        // stream is stuck.
                        if produced == 0,
                           stream.src_size == srcBefore {
                            throw BackupZipError.invalidArchive
                        }
                    }
                }
                if ended {
                    guard nextChunk == nil else {
                        // Compressed data ended before the
                        // entry's bytes did.
                        throw BackupZipError.invalidArchive
                    }
                    return
                }
                if isLast {
                    throw BackupZipError.invalidArchive
                }
            }
        }
    }

    fileprivate static func dataReader(
        _ data: Data
    ) -> () throws -> Data? {
        var offset = 0
        return {
            guard offset < data.count else { return nil }
            let end = min(offset + chunkSize, data.count)
            defer { offset = end }
            return data.subdata(in: offset..<end)
        }
    }

    fileprivate static func fileReader(
        _ handle: FileHandle, length: UInt64?
    ) -> () throws -> Data? {
        var remaining = length
        return {
            if let remaining, remaining == 0 { return nil }
            let wanted = remaining.map {
                Int(min(UInt64(chunkSize), $0))
            } ?? chunkSize
            let data = handle.readData(ofLength: wanted)
            if let left = remaining {
                guard UInt64(data.count) <= left else {
                    throw BackupZipError.invalidArchive
                }
                remaining = left - UInt64(data.count)
                if data.isEmpty, left > 0 {
                    throw BackupZipError.invalidArchive
                }
            }
            return data.isEmpty ? nil : data
        }
    }

    fileprivate static func sourceReader(
        _ source: Source
    ) throws -> (read: () throws -> Data?, close: () -> Void) {
        switch source {
        case .data(let data):
            return (dataReader(data), {})
        case .file(let url):
            let handle = try FileHandle(forReadingFrom: url)
            return (fileReader(handle, length: nil),
                    { try? handle.close() })
        }
    }

    // MARK: Writing

    private struct WrittenEntry {
        var name: String
        var method: UInt16
        var crc: UInt32
        var compressedSize: UInt64
        var uncompressedSize: UInt64
        var localHeaderOffset: UInt64
        var dosTime: UInt16
        var dosDate: UInt16
    }

    private static func dosDateTime(
        _ date: Date
    ) -> (time: UInt16, date: UInt16) {
        let parts = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: date)
        let year = min(max(parts.year ?? 1980, 1980), 2107)
        let dosDate = UInt16(year - 1980) << 9
            | UInt16(parts.month ?? 1) << 5
            | UInt16(parts.day ?? 1)
        let dosTime = UInt16(parts.hour ?? 0) << 11
            | UInt16(parts.minute ?? 0) << 5
            | UInt16((parts.second ?? 0) / 2)
        return (dosTime, dosDate)
    }

    /// Writes the entries as one ZIP file. The file is
    /// built at a temporary name beside the destination and
    /// moved into place only when complete, so a failure
    /// never leaves a half-written ZIP at `destination`.
    static func write(
        entries: [EntryInput], to destination: URL,
        date: Date = Date()
    ) throws {
        let fileManager = FileManager.default
        let directory = destination.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(
            ".backup-zip-\(UUID().uuidString).tmp")
        do {
            try writeEntries(
                entries, to: temporary, date: date)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(
                at: temporary, to: destination)
        } catch {
            try? fileManager.removeItem(at: temporary)
            throw error
        }
    }

    private static func writeEntries(
        _ entries: [EntryInput], to url: URL, date: Date
    ) throws {
        let fileManager = FileManager.default
        guard fileManager.createFile(
            atPath: url.path, contents: nil) else {
            throw BackupZipError.writeFailed
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var offset: UInt64 = 0
        func writeData(_ data: Data) throws {
            try handle.write(contentsOf: data)
            offset += UInt64(data.count)
        }
        let (dosTime, dosDate) = dosDateTime(date)
        var written: [WrittenEntry] = []

        for entry in entries {
            // Deflate into a temporary file first so the
            // local header can carry the real sizes and CRC
            // (no data descriptors), and so an entry that
            // does not shrink can be stored instead.
            let compressedURL = fileManager.temporaryDirectory
                .appendingPathComponent(
                    "backup-zip-entry-\(UUID().uuidString).tmp")
            defer { try? fileManager.removeItem(at: compressedURL) }
            guard fileManager.createFile(
                atPath: compressedURL.path, contents: nil) else {
                throw BackupZipError.writeFailed
            }
            let compressedHandle = try FileHandle(
                forWritingTo: compressedURL)
            let (read, close) = try sourceReader(entry.source)
            let transformer = Transformer(
                readChunk: read,
                writeChunk: {
                    try compressedHandle.write(contentsOf: $0)
                })
            do {
                try transformer.transform(
                    operation: COMPRESSION_STREAM_ENCODE)
            } catch {
                close()
                try? compressedHandle.close()
                throw error
            }
            close()
            try compressedHandle.close()

            let uncompressedSize = transformer.inputCount
            let useDeflate = transformer.outputCount
                < uncompressedSize
            let method: UInt16 = useDeflate ? 8 : 0
            let compressedSize = useDeflate
                ? transformer.outputCount : uncompressedSize
            let needsZip64 = uncompressedSize >= 0xFFFF_FFFF
                || compressedSize >= 0xFFFF_FFFF
            let nameData = Data(entry.name.utf8)
            var header = Data()
            header.appendLE(UInt32(0x0403_4B50))
            header.appendLE(UInt16(needsZip64 ? 45 : 20))
            header.appendLE(UInt16(0x0800)) // UTF-8 names
            header.appendLE(method)
            header.appendLE(dosTime)
            header.appendLE(dosDate)
            header.appendLE(transformer.inputCRCValue)
            header.appendLE(needsZip64
                ? UInt32(0xFFFF_FFFF)
                : UInt32(compressedSize))
            header.appendLE(needsZip64
                ? UInt32(0xFFFF_FFFF)
                : UInt32(uncompressedSize))
            header.appendLE(UInt16(nameData.count))
            if needsZip64 {
                header.appendLE(UInt16(20))
                header.append(nameData)
                header.appendLE(UInt16(0x0001))
                header.appendLE(UInt16(16))
                header.appendLE(uncompressedSize)
                header.appendLE(compressedSize)
            } else {
                header.appendLE(UInt16(0))
                header.append(nameData)
            }
            let localHeaderOffset = offset
            try writeData(header)

            let bodySource: Source = useDeflate
                ? .file(compressedURL) : entry.source
            let (bodyRead, bodyClose) = try sourceReader(bodySource)
            let copier = Transformer(
                readChunk: bodyRead,
                writeChunk: { try writeData($0) })
            do {
                try copier.copyStored()
            } catch {
                bodyClose()
                throw error
            }
            bodyClose()
            guard copier.outputCount == compressedSize else {
                throw BackupZipError.writeFailed
            }
            written.append(WrittenEntry(
                name: entry.name, method: method,
                crc: transformer.inputCRCValue,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localHeaderOffset,
                dosTime: dosTime, dosDate: dosDate))
        }

        let centralOffset = offset
        for entry in written {
            let nameData = Data(entry.name.utf8)
            let zip64Uncompressed =
                entry.uncompressedSize >= 0xFFFF_FFFF
            let zip64Compressed =
                entry.compressedSize >= 0xFFFF_FFFF
            let zip64Offset =
                entry.localHeaderOffset >= 0xFFFF_FFFF
            var extra = Data()
            if zip64Uncompressed || zip64Compressed || zip64Offset {
                var values = Data()
                if zip64Uncompressed {
                    values.appendLE(entry.uncompressedSize)
                }
                if zip64Compressed {
                    values.appendLE(entry.compressedSize)
                }
                if zip64Offset {
                    values.appendLE(entry.localHeaderOffset)
                }
                extra.appendLE(UInt16(0x0001))
                extra.appendLE(UInt16(values.count))
                extra.append(values)
            }
            var central = Data()
            central.appendLE(UInt32(0x0201_4B50))
            central.appendLE(UInt16((3 << 8) | 45))
            central.appendLE(UInt16(
                extra.isEmpty ? 20 : 45))
            central.appendLE(UInt16(0x0800))
            central.appendLE(entry.method)
            central.appendLE(entry.dosTime)
            central.appendLE(entry.dosDate)
            central.appendLE(entry.crc)
            central.appendLE(zip64Compressed
                ? UInt32(0xFFFF_FFFF)
                : UInt32(entry.compressedSize))
            central.appendLE(zip64Uncompressed
                ? UInt32(0xFFFF_FFFF)
                : UInt32(entry.uncompressedSize))
            central.appendLE(UInt16(nameData.count))
            central.appendLE(UInt16(extra.count))
            central.appendLE(UInt16(0)) // comment
            central.appendLE(UInt16(0)) // disk start
            central.appendLE(UInt16(0)) // internal attributes
            central.appendLE(UInt32(0o100644) << 16)
            central.appendLE(zip64Offset
                ? UInt32(0xFFFF_FFFF)
                : UInt32(entry.localHeaderOffset))
            central.append(nameData)
            central.append(extra)
            try writeData(central)
        }
        let centralSize = offset - centralOffset
        let count = UInt64(written.count)
        let needsZip64 = count >= 0xFFFF
            || centralSize >= 0xFFFF_FFFF
            || centralOffset >= 0xFFFF_FFFF
        if needsZip64 {
            let zip64Offset = offset
            var zip64 = Data()
            zip64.appendLE(UInt32(0x0606_4B50))
            zip64.appendLE(UInt64(44))
            zip64.appendLE(UInt16((3 << 8) | 45))
            zip64.appendLE(UInt16(45))
            zip64.appendLE(UInt32(0))
            zip64.appendLE(UInt32(0))
            zip64.appendLE(count)
            zip64.appendLE(count)
            zip64.appendLE(centralSize)
            zip64.appendLE(centralOffset)
            try writeData(zip64)
            var locator = Data()
            locator.appendLE(UInt32(0x0706_4B50))
            locator.appendLE(UInt32(0))
            locator.appendLE(zip64Offset)
            locator.appendLE(UInt32(1))
            try writeData(locator)
        }
        var end = Data()
        end.appendLE(UInt32(0x0605_4B50))
        end.appendLE(UInt16(0))
        end.appendLE(UInt16(0))
        end.appendLE(count >= 0xFFFF
            ? UInt16(0xFFFF) : UInt16(count))
        end.appendLE(count >= 0xFFFF
            ? UInt16(0xFFFF) : UInt16(count))
        end.appendLE(centralSize >= 0xFFFF_FFFF
            ? UInt32(0xFFFF_FFFF) : UInt32(centralSize))
        end.appendLE(centralOffset >= 0xFFFF_FFFF
            ? UInt32(0xFFFF_FFFF) : UInt32(centralOffset))
        end.appendLE(UInt16(0))
        try writeData(end)
        try handle.synchronize()
    }

    // MARK: Reading

    struct CentralEntry {
        var name: String
        var method: UInt16
        var flags: UInt16
        var crc: UInt32
        var compressedSize: UInt64
        var uncompressedSize: UInt64
        var localHeaderOffset: UInt64
        var isDirectory: Bool { name.hasSuffix("/") }
    }

    /// Parses and validates the central directory. Entry
    /// bodies are not read here; extraction verifies each
    /// entry's size and CRC as it streams out.
    static func centralDirectory(
        of url: URL
    ) throws -> [CentralEntry] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let fileSize = try handle.seekToEnd()
        guard fileSize >= 22 else {
            throw BackupZipError.invalidArchive
        }
        func readExact(
            at position: UInt64, count: Int
        ) throws -> Data {
            guard count >= 0,
                  position <= fileSize,
                  UInt64(count) <= fileSize - position else {
                throw BackupZipError.invalidArchive
            }
            try handle.seek(toOffset: position)
            let data = handle.readData(ofLength: count)
            guard data.count == count else {
                throw BackupZipError.invalidArchive
            }
            return data
        }

        let tailCount = Int(min(fileSize, 22 + 65_535))
        let tail = try readExact(
            at: fileSize - UInt64(tailCount), count: tailCount)
        var endOffset: Int?
        var index = tailCount - 22
        while index >= 0 {
            if tail.leUInt32(at: index) == 0x0605_4B50,
               index + 22 + Int(tail.leUInt16(at: index + 20))
                   == tailCount {
                endOffset = index
                break
            }
            index -= 1
        }
        guard let endIndex = endOffset else {
            throw BackupZipError.invalidArchive
        }
        let end = tail.subdata(in: endIndex..<(endIndex + 22))
        var count = UInt64(end.leUInt16(at: 10))
        var centralSize = UInt64(end.leUInt32(at: 12))
        var centralOffset = UInt64(end.leUInt32(at: 16))
        if count == 0xFFFF || centralSize == 0xFFFF_FFFF
            || centralOffset == 0xFFFF_FFFF {
            // ZIP64 locator sits just before the end record.
            let endRecordPosition = fileSize
                - UInt64(tailCount - endIndex)
            guard endRecordPosition >= 20 else {
                throw BackupZipError.invalidArchive
            }
            let locatorPosition = endRecordPosition - 20
            let locator = try readExact(
                at: locatorPosition, count: 20)
            guard locator.leUInt32(at: 0) == 0x0706_4B50 else {
                throw BackupZipError.invalidArchive
            }
            let zip64Position = locator.leUInt64(at: 8)
            let zip64 = try readExact(
                at: zip64Position, count: 56)
            guard zip64.leUInt32(at: 0) == 0x0606_4B50,
                  zip64.leUInt64(at: 4) >= 44 else {
                throw BackupZipError.invalidArchive
            }
            count = zip64.leUInt64(at: 32)
            centralSize = zip64.leUInt64(at: 40)
            centralOffset = zip64.leUInt64(at: 48)
        }
        guard centralOffset <= fileSize,
              centralSize <= fileSize - centralOffset else {
            throw BackupZipError.invalidArchive
        }

        var entries: [CentralEntry] = []
        var seenNames: Set<String> = []
        var position = centralOffset
        let centralEnd = centralOffset + centralSize
        for _ in 0..<count {
            let fixed = try readExact(at: position, count: 46)
            guard fixed.leUInt32(at: 0) == 0x0201_4B50 else {
                throw BackupZipError.invalidArchive
            }
            let flags = fixed.leUInt16(at: 8)
            let method = fixed.leUInt16(at: 10)
            let crc = fixed.leUInt32(at: 16)
            var compressedSize = UInt64(fixed.leUInt32(at: 20))
            var uncompressedSize = UInt64(fixed.leUInt32(at: 24))
            let nameLength = Int(fixed.leUInt16(at: 28))
            let extraLength = Int(fixed.leUInt16(at: 30))
            let commentLength = Int(fixed.leUInt16(at: 32))
            var localOffset = UInt64(fixed.leUInt32(at: 42))
            let variableLength = nameLength + extraLength
                + commentLength
            let variable = try readExact(
                at: position + 46, count: variableLength)
            guard let name = String(
                data: variable.subdata(in: 0..<nameLength),
                encoding: .utf8), !name.isEmpty,
                seenNames.insert(name).inserted else {
                throw BackupZipError.invalidArchive
            }
            // ZIP64 extra field: values appear in the order
            // uncompressed size, compressed size, local
            // offset, for whichever fixed field is saturated.
            var extraIndex = nameLength
            let extraEnd = nameLength + extraLength
            while extraIndex + 4 <= extraEnd {
                let fieldID = variable.leUInt16(at: extraIndex)
                let fieldSize = Int(
                    variable.leUInt16(at: extraIndex + 2))
                let fieldStart = extraIndex + 4
                guard fieldStart + fieldSize <= extraEnd else {
                    throw BackupZipError.invalidArchive
                }
                if fieldID == 0x0001 {
                    var cursor = fieldStart
                    func nextValue() throws -> UInt64 {
                        guard cursor + 8
                            <= fieldStart + fieldSize else {
                            throw BackupZipError.invalidArchive
                        }
                        defer { cursor += 8 }
                        return variable.leUInt64(at: cursor)
                    }
                    if uncompressedSize == 0xFFFF_FFFF {
                        uncompressedSize = try nextValue()
                    }
                    if compressedSize == 0xFFFF_FFFF {
                        compressedSize = try nextValue()
                    }
                    if localOffset == 0xFFFF_FFFF {
                        localOffset = try nextValue()
                    }
                }
                extraIndex = fieldStart + fieldSize
            }
            guard flags & 0x0001 == 0, // not encrypted
                  method == 0 || method == 8 else {
                throw BackupZipError.unsupportedArchive
            }
            entries.append(CentralEntry(
                name: name, method: method, flags: flags,
                crc: crc, compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localOffset))
            position += UInt64(46 + variableLength)
        }
        guard position == centralEnd else {
            throw BackupZipError.invalidArchive
        }
        return entries
    }

    /// Streams one entry out, verifying its uncompressed
    /// size and CRC. A partial destination file is removed
    /// on failure by the caller.
    static func extract(
        entry: CentralEntry, from url: URL,
        writeChunk: @escaping (Data) throws -> Void
    ) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let fileSize = try handle.seekToEnd()
        guard entry.localHeaderOffset <= fileSize,
              fileSize - entry.localHeaderOffset >= 30 else {
            throw BackupZipError.invalidArchive
        }
        try handle.seek(toOffset: entry.localHeaderOffset)
        let fixed = handle.readData(ofLength: 30)
        guard fixed.count == 30,
              fixed.leUInt32(at: 0) == 0x0403_4B50 else {
            throw BackupZipError.invalidArchive
        }
        let nameLength = Int(fixed.leUInt16(at: 26))
        let extraLength = Int(fixed.leUInt16(at: 28))
        let nameData = handle.readData(ofLength: nameLength)
        guard String(data: nameData, encoding: .utf8)
            == entry.name else {
            throw BackupZipError.invalidArchive
        }
        let dataOffset = entry.localHeaderOffset + 30
            + UInt64(nameLength + extraLength)
        guard dataOffset <= fileSize,
              entry.compressedSize <= fileSize - dataOffset
        else {
            throw BackupZipError.invalidArchive
        }
        try handle.seek(toOffset: dataOffset)
        let transformer = Transformer(
            readChunk: fileReader(
                handle, length: entry.compressedSize),
            writeChunk: writeChunk)
        if entry.method == 0 {
            try transformer.copyStored()
        } else {
            try transformer.transform(
                operation: COMPRESSION_STREAM_DECODE)
        }
        guard transformer.inputCount == entry.compressedSize,
              transformer.outputCount == entry.uncompressedSize,
              transformer.outputCRCValue == entry.crc else {
            throw BackupZipError.invalidArchive
        }
    }

    static func extractData(
        entry: CentralEntry, from url: URL, limit: UInt64
    ) throws -> Data {
        guard entry.uncompressedSize <= limit else {
            throw BackupZipError.invalidArchive
        }
        var data = Data()
        data.reserveCapacity(
            Int(min(entry.uncompressedSize, 16 * 1024 * 1024)))
        try extract(entry: entry, from: url) {
            data.append($0)
        }
        return data
    }

    static func extractFile(
        entry: CentralEntry, from url: URL, to destination: URL
    ) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        guard fileManager.createFile(
            atPath: destination.path, contents: nil) else {
            throw BackupZipError.writeFailed
        }
        let handle = try FileHandle(forWritingTo: destination)
        do {
            try extract(entry: entry, from: url) {
                try handle.write(contentsOf: $0)
            }
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }
}

// MARK: - Backup ZIP layout

/// The one place that knows the backup ZIP layout:
/// `backup.json`, `manifest.json`, and the saved-page
/// archives the manifest lists. Writing and reading both go
/// through here so they cannot drift apart.
enum BackupArchiveFile {
    struct PageFile {
        var page: SavedPageBackupManifest.Page
        /// Nil for a text-only novel page.
        var fileURL: URL?
        var novelFileURL: URL? = nil
        /// Kept image files, by img name, matching
        /// `page.novelImages`.
        var novelImageFileURLs: [String: URL] = [:]
    }

    /// One saved page extracted from a backup ZIP:
    /// staged files the caller copies out of. Either
    /// side may be absent (text-only page, or a page
    /// without extraction), never both.
    struct StagedSavedPage {
        var archiveURL: URL?
        var novelTextURL: URL?
        var novelImageURLs: [(
            fileName: String, url: URL
        )] = []
    }

    static func write(
        backupJSON: Data,
        manifest: SavedPageBackupManifest,
        pageFiles: [PageFile],
        to destination: URL
    ) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let manifestData = try encoder.encode(manifest)
        var entries: [BackupZipArchive.EntryInput] = [
            .init(name: SavedPageBackupManifest.backupEntryName,
                  source: .data(backupJSON)),
            .init(name: SavedPageBackupManifest.manifestEntryName,
                  source: .data(manifestData))
        ]
        // A page shared by several registrations appears
        // once per registration in the catalogue but its
        // body is stored once, under the one archivePath
        // they all carry. Two different bodies under one
        // name would make the ZIP unreadable (the reader
        // rejects duplicate entry names), so that is a
        // write failure here rather than a broken backup.
        var fileByPath: [String: URL] = [:]
        func addEntry(path: String, fileURL: URL) throws {
            if let existing = fileByPath[path] {
                guard existing.standardizedFileURL
                        == fileURL.standardizedFileURL
                else {
                    throw BackupZipError.writeFailed
                }
            } else {
                fileByPath[path] = fileURL
                entries.append(.init(
                    name: path, source: .file(fileURL)))
            }
        }
        for pageFile in pageFiles {
            if let fileURL = pageFile.fileURL {
                try addEntry(
                    path: pageFile.page.archivePath,
                    fileURL: fileURL)
            }
            if let novelTextPath = pageFile.page.novelTextPath,
               let novelFileURL = pageFile.novelFileURL {
                try addEntry(
                    path: novelTextPath,
                    fileURL: novelFileURL)
            }
            for image in pageFile.page.novelImages ?? [] {
                guard let fileURL = pageFile
                    .novelImageFileURLs[image.fileName]
                else {
                    throw BackupZipError.writeFailed
                }
                try addEntry(
                    path: image.path, fileURL: fileURL)
            }
        }
        try BackupZipArchive.write(
            entries: entries, to: destination,
            date: manifest.createdAt)
    }

    /// Reads the catalogue and the backup JSON, checking
    /// that the ZIP contains exactly what the catalogue
    /// lists. Saved-page bodies are verified when they are
    /// extracted for a restore, before anything is changed.
    static func read(
        at url: URL
    ) throws -> (backupJSON: Data,
                 manifest: SavedPageBackupManifest) {
        let entries = try BackupZipArchive.centralDirectory(of: url)
        let files = entries.filter { !$0.isDirectory }
        let byName = Dictionary(
            uniqueKeysWithValues: files.map { ($0.name, $0) })
        guard let manifestEntry = byName[
            SavedPageBackupManifest.manifestEntryName],
              let backupEntry = byName[
                SavedPageBackupManifest.backupEntryName]
        else {
            throw BackupZipError.invalidArchive
        }
        let manifestData = try BackupZipArchive.extractData(
            entry: manifestEntry, from: url,
            limit: 64 * 1024 * 1024)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(
            SavedPageBackupManifest.self, from: manifestData)
        guard manifest.format
                == SavedPageBackupManifest.formatName,
              SavedPageBackupManifest.readableVersions
                .contains(manifest.version)
        else {
            throw BackupZipError.unsupportedArchive
        }
        if !manifest.includesSavedPages,
           !manifest.pages.isEmpty {
            throw BackupZipError.invalidArchive
        }
        var expectedNames: Set<String> = [
            SavedPageBackupManifest.backupEntryName,
            SavedPageBackupManifest.manifestEntryName
        ]
        var seenPages: Set<String> = []
        // Pages sharing one archive entry must be the
        // same page: one normalized URL, one file name,
        // one size. Anything else claiming one entry for
        // two different pages is not a backup this app
        // wrote. (Older backups never share an entry, so
        // this only ever sees the shared form.)
        var sharedEntryOwner: [String: String] = [:]
        for page in manifest.pages {
            let hasArchive = page.hasArchive ?? true
            guard page.archivePath.hasPrefix("saved-pages/"),
                  !page.archivePath.contains(".."),
                  !page.archivePath.contains("\\"),
                  URL(fileURLWithPath: page.archivePath)
                      .lastPathComponent == page.fileName,
                  page.byteCount >= 0,
                  hasArchive || page.byteCount == 0,
                  hasArchive
                      || page.novelTextPath != nil,
                  let pageURL = URL(string: page.pageURLString),
                  pageURL.scheme == "http"
                      || pageURL.scheme == "https",
                  page.normalizedURL
                      == PageArchiveStore.normalizedPageKey(pageURL),
                  seenPages.insert(
                      page.siteID.uuidString + "|"
                          + page.normalizedURL).inserted
            else {
                throw BackupZipError.invalidArchive
            }
            if hasArchive {
                guard let entry = byName[page.archivePath],
                      entry.uncompressedSize
                          == UInt64(page.byteCount)
                else {
                    throw BackupZipError.invalidArchive
                }
                let owner = page.normalizedURL + "|"
                    + page.fileName + "|"
                    + String(page.byteCount)
                if let existing =
                    sharedEntryOwner[page.archivePath],
                   existing != owner {
                    throw BackupZipError.invalidArchive
                }
                sharedEntryOwner[page.archivePath] = owner
                expectedNames.insert(page.archivePath)
            }
            if let novelTextPath = page.novelTextPath {
                guard novelTextPath.hasPrefix("saved-pages/"),
                      !novelTextPath.contains(".."),
                      !novelTextPath.contains("\\"),
                      novelTextPath.hasSuffix(".noveltext"),
                      let novelByteCount =
                          page.novelTextByteCount,
                      novelByteCount >= 0,
                      let entry = byName[novelTextPath],
                      entry.uncompressedSize
                          == UInt64(novelByteCount)
                else {
                    throw BackupZipError.invalidArchive
                }
                let owner = page.normalizedURL + "|novel|"
                    + String(novelByteCount)
                if let existing =
                    sharedEntryOwner[novelTextPath],
                   existing != owner {
                    throw BackupZipError.invalidArchive
                }
                sharedEntryOwner[novelTextPath] = owner
                expectedNames.insert(novelTextPath)
            }
            var seenImageNames: Set<String> = []
            for image in page.novelImages ?? [] {
                guard page.novelTextPath != nil,
                      image.fileName.hasPrefix("img"),
                      !image.fileName.contains("/"),
                      !image.fileName.contains("\\"),
                      seenImageNames.insert(
                        image.fileName).inserted,
                      image.path.hasPrefix("saved-pages/"),
                      !image.path.contains(".."),
                      !image.path.contains("\\"),
                      URL(fileURLWithPath: image.path)
                        .lastPathComponent
                        == image.fileName,
                      image.byteCount >= 0,
                      let entry = byName[image.path],
                      entry.uncompressedSize
                          == UInt64(image.byteCount)
                else {
                    throw BackupZipError.invalidArchive
                }
                let owner = page.normalizedURL
                    + "|novel-image|" + image.fileName
                    + "|" + String(image.byteCount)
                if let existing =
                    sharedEntryOwner[image.path],
                   existing != owner {
                    throw BackupZipError.invalidArchive
                }
                sharedEntryOwner[image.path] = owner
                expectedNames.insert(image.path)
            }
        }
        // 保存待ち travels whether or not saved-page
        // bodies are included. Each entry must name a
        // fetchable page, once: a repeated normalized
        // URL would queue the same page twice.
        var seenPending: Set<String> = []
        for pending in manifest.pendingSavedPages ?? [] {
            guard pending.failureCount >= 0,
                  let pageURL = URL(
                      string: pending.pageURLString),
                  pageURL.scheme == "http"
                      || pageURL.scheme == "https",
                  pending.normalizedURL
                      == PageArchiveStore
                          .normalizedPageKey(pageURL),
                  seenPending.insert(
                      pending.normalizedURL).inserted
            else {
                throw BackupZipError.invalidArchive
            }
        }
        var seenExtractionJobs: Set<String> = []
        for job in manifest.novelExtractionJobs ?? [] {
            guard job.sequence >= 0,
                  job.priorityRawValue == 0
                      || job.priorityRawValue == 1,
                  let pageURL = URL(
                      string: job.pageURLString),
                  pageURL.scheme == "http"
                      || pageURL.scheme == "https",
                  job.normalizedURL
                      == PageArchiveStore
                          .normalizedURLKey(pageURL),
                  seenExtractionJobs.insert(
                      (job.siteID?.uuidString ?? "")
                          + "|" + job.normalizedURL)
                      .inserted
            else {
                throw BackupZipError.invalidArchive
            }
        }
        var seenExtractionFailures: Set<String> = []
        for failure in manifest.novelExtractionFailures ?? [] {
            guard let pageURL = URL(
                      string: failure.pageURLString),
                  pageURL.scheme == "http"
                      || pageURL.scheme == "https",
                  failure.normalizedURL
                      == PageArchiveStore
                          .normalizedURLKey(pageURL),
                  seenExtractionFailures.insert(
                      (failure.siteID?.uuidString ?? "")
                          + "|" + failure.normalizedURL)
                      .inserted
            else {
                throw BackupZipError.invalidArchive
            }
        }
        guard Set(byName.keys) == expectedNames else {
            throw BackupZipError.invalidArchive
        }
        // The backup JSON is read whole, exactly as the old
        // JSON-only backup was; saved pages never are.
        let backupJSON = try BackupZipArchive.extractData(
            entry: backupEntry, from: url,
            limit: UInt64.max)
        return (backupJSON, manifest)
    }

    /// Extracts every listed saved page into `directory`
    /// (one staged file per archive entry, returned once
    /// per manifest page in manifest order, so pages
    /// sharing an entry share the staged file too),
    /// verifying sizes and CRCs. Throws before returning
    /// anything when a page is broken, so the caller can
    /// abandon the restore with current data untouched.
    /// The caller copies out of the staged files, never
    /// moves them, so sharing one is safe.
    static func extractSavedPages(
        zipURL: URL, manifest: SavedPageBackupManifest,
        to directory: URL
    ) throws -> [StagedSavedPage] {
        let entries = try BackupZipArchive.centralDirectory(
            of: zipURL)
        let byName = Dictionary(
            uniqueKeysWithValues: entries.map { ($0.name, $0) })
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        var stagedByPath: [String: URL] = [:]
        func stage(
            path: String, index: Int, suffix: String
        ) throws -> URL {
            if let shared = stagedByPath[path] {
                return shared
            }
            guard let entry = byName[path] else {
                throw BackupZipError.invalidArchive
            }
            let destination = directory.appendingPathComponent(
                "\(index).\(suffix)")
            try BackupZipArchive.extractFile(
                entry: entry, from: zipURL, to: destination)
            stagedByPath[path] = destination
            return destination
        }
        var staged: [StagedSavedPage] = []
        for (index, page) in manifest.pages.enumerated() {
            var result = StagedSavedPage()
            if page.hasArchive ?? true {
                result.archiveURL = try stage(
                    path: page.archivePath, index: index,
                    suffix: "webarchive")
            }
            if let novelTextPath = page.novelTextPath {
                result.novelTextURL = try stage(
                    path: novelTextPath, index: index,
                    suffix: "noveltext")
            }
            for image in page.novelImages ?? [] {
                let url = try stage(
                    path: image.path, index: index,
                    suffix: image.fileName)
                result.novelImageURLs.append((
                    fileName: image.fileName, url: url))
            }
            staged.append(result)
        }
        return staged
    }
}

// MARK: - Little-endian helpers

extension Data {
    fileprivate mutating func appendLE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8(value >> 8))
    }
    fileprivate mutating func appendLE(_ value: UInt32) {
        for shift in [0, 8, 16, 24] {
            append(UInt8((value >> shift) & 0xFF))
        }
    }
    fileprivate mutating func appendLE(_ value: UInt64) {
        for shift in stride(from: 0, to: 64, by: 8) {
            append(UInt8((value >> shift) & 0xFF))
        }
    }
    fileprivate func leUInt16(at index: Int) -> UInt16 {
        UInt16(self[index]) | UInt16(self[index + 1]) << 8
    }
    fileprivate func leUInt32(at index: Int) -> UInt32 {
        UInt32(leUInt16(at: index))
            | UInt32(leUInt16(at: index + 2)) << 16
    }
    fileprivate func leUInt64(at index: Int) -> UInt64 {
        UInt64(leUInt32(at: index))
            | UInt64(leUInt32(at: index + 4)) << 32
    }
}
