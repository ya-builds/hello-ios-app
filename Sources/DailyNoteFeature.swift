import PhotosUI
import SwiftUI
import UIKit

// MARK: - Daily note photo store

/// Compressed copies of the one photo attached to a day's note
/// (「今日の一言＋写真」). The originals in the photo library are
/// never modified. Files live in the app container under
/// Application Support/DailyNotePhotos and are named with a fresh
/// UUID on every change, so a changed photo never shows a stale
/// cached image. Files no day record references any more (photo
/// removed or changed, note deleted, backup replaced) are pruned
/// after each save/import.
enum DailyNotePhotoStore {
    /// One bounded cache (the 写真キャッシュの上限
    /// setting, 16 MB until set) for full
    /// images, display-size thumbnails and resized
    /// JPEG copies together, the same shape as task
    /// photos. File names are fresh UUIDs on every
    /// photo change, so a cached copy can never be a
    /// stale photo.
    private static let cache = BoundedPhotoCache.make()

    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
        return base.appendingPathComponent("DailyNotePhotos", isDirectory: true)
    }

    private static func fileURL(_ fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    /// Saves compressed photo data under a new file name and returns
    /// that name, or nil when the data is not a readable image or
    /// the file could not be written. Compression (long side at
    /// most 1200pt, JPEG) is shared with task photos.
    static func save(data: Data) -> String? {
        guard let compressed = TaskPhotoStore.compressedData(from: data) else { return nil }
        let fileName = "\(UUID().uuidString).jpg"
        do {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
            try compressed.write(to: fileURL(fileName), options: .atomic)
            return fileName
        } catch {
            return nil
        }
    }

    static func loadData(fileName: String?) -> Data? {
        guard let fileName, !fileName.isEmpty else { return nil }
        return try? Data(contentsOf: fileURL(fileName))
    }

    /// Whether the photo file is there, without
    /// reading or decoding it: the list strip asks
    /// this instead of loading the whole image just
    /// to know a photo exists.
    static func hasPhoto(fileName: String?) -> Bool {
        guard let fileName, !fileName.isEmpty
        else { return false }
        return FileManager.default.fileExists(
            atPath: fileURL(fileName).path)
    }

    static func loadImage(fileName: String?) -> UIImage? {
        guard let fileName, !fileName.isEmpty else { return nil }
        return BoundedPhotoCache.fullImage(
            cache: cache, fileName: fileName,
            fileURL: fileURL(fileName))
    }

    static func loadImage(
        fileName: String?, displaySize: CGSize,
        displayScale: CGFloat
    ) -> UIImage? {
        guard let fileName, !fileName.isEmpty
        else { return nil }
        return BoundedPhotoCache.displayImage(
            cache: cache, fileName: fileName,
            fileURL: fileURL(fileName),
            displaySize: displaySize,
            displayScale: displayScale)
    }

    /// Small JPEG copy for surfaces without a shared file
    /// (the Watch snapshot), resized once per photo and
    /// reused while the photo is unchanged.
    static func resizedJPEGData(
        fileName: String, maxSide: CGFloat,
        compressionQuality: CGFloat
    ) -> Data? {
        let key = "jpeg|\(fileName)|\(maxSide)"
            + "|\(compressionQuality)"
        if let cached = cache.object(
            forKey: key as NSString) as? NSData {
            return cached as Data
        }
        guard let image = loadImage(fileName: fileName)
        else { return nil }
        let scale = min(
            1, maxSide / max(image.size.width, image.size.height))
        let target = CGSize(
            width: max(1, image.size.width * scale),
            height: max(1, image.size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let data = resized.jpegData(
            compressionQuality: compressionQuality)
        else { return nil }
        cache.setObject(
            data as NSData, forKey: key as NSString,
            cost: data.count)
        return data
    }

    /// Deletes every stored photo file that no day record
    /// references, so removed photos do not leave files behind.
    static func pruneUnreferenced(referenced: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        var pruned = false
        for file in files where !referenced.contains(file.lastPathComponent) {
            pruned = true
            try? FileManager.default.removeItem(at: file)
        }
        // Cached copies are keyed by size as well as
        // file name, and a pruned file name is never
        // reused; dropping the whole bounded cache on
        // this prune is simpler than tracking every
        // size, and photos reload from file.
        if pruned { cache.removeAllObjects() }
    }
}

/// A daily note photo shown at a fixed size, cropped to fill.
struct DailyNotePhotoView: View {
    let fileName: String?
    /// Nil stretches to the available width.
    var width: CGFloat?
    var height: CGFloat
    var cornerRadius: CGFloat = 10
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let image = DailyNotePhotoStore.loadImage(
            fileName: fileName,
            displaySize: CGSize(
                width: width
                    ?? UIScreen.main.bounds.width,
                height: height),
            displayScale: displayScale) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .frame(maxWidth: width == nil ? .infinity : nil)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                .accessibilityLabel("その日の写真")
        }
    }
}

/// Identifies which logical day the daily note editor is editing,
/// for `sheet(item:)`.
struct DailyNoteEditorTarget: Identifiable {
    let logicalDay: Date
    var id: TimeInterval { logicalDay.timeIntervalSince1970 }
}

// MARK: - Daily note editor

/// Edits one day's note: a one-line memo and/or one photo. Either
/// one alone can be saved; clearing both (or the delete button)
/// removes the note. The photo is held as compressed data while
/// editing and only written to DailyNotePhotoStore on save, so
/// cancelling changes nothing.
struct DailyNoteEditorView: View {
    @Environment(\.dismiss) private var dismiss

    /// Calendar date of the logical day being edited.
    let logicalDay: Date
    private let hadEntry: Bool
    var onSave: (String, Data?) -> Void
    var onDelete: () -> Void

    @State private var memoText: String
    @State private var photoData: Data?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showingDeleteConfirm = false
    @State private var photoLoadFailed = false

    init(logicalDay: Date,
         memo: String?,
         photoData: Data?,
         onSave: @escaping (String, Data?) -> Void,
         onDelete: @escaping () -> Void) {
        self.logicalDay = logicalDay
        self.hadEntry = !(memo ?? "").isEmpty || photoData != nil
        self.onSave = onSave
        self.onDelete = onDelete
        _memoText = State(initialValue: memo ?? "")
        _photoData = State(initialValue: photoData)
    }

    private var dateText: String {
        let calendar = Calendar.current
        let month = calendar.component(.month, from: logicalDay)
        let day = calendar.component(.day, from: logicalDay)
        let weekday = ["日", "月", "火", "水", "木", "金", "土"][calendar.component(.weekday, from: logicalDay) - 1]
        let isToday = calendar.isDate(logicalDay, inSameDayAs: DayBoundary.logicalDate(for: Date()))
        return "\(month)月\(day)日（\(weekday)）" + (isToday ? "・今日" : "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(dateText) {
                    TextField("一言メモ", text: $memoText, axis: .vertical)
                        .lineLimit(1...3)
                    if let photoData, let image = UIImage(data: photoData) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 220)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityLabel("その日の写真")
                    }
                    HStack(spacing: 12) {
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            Label(photoData == nil ? "写真を選ぶ" : "写真を変える",
                                  systemImage: "photo")
                        }
                        .onChange(of: pickerItem) { _, item in
                            guard let item else { return }
                            Task {
                                if let data = try? await item.loadTransferable(type: Data.self),
                                   let compressed = TaskPhotoStore.compressedData(from: data) {
                                    photoData = compressed
                                    photoLoadFailed = false
                                } else {
                                    photoLoadFailed = true
                                }
                                pickerItem = nil
                            }
                        }
                        if photoData != nil {
                            Button(role: .destructive) {
                                photoData = nil
                            } label: {
                                Label("写真を外す", systemImage: "photo.badge.minus")
                            }
                        }
                    }
                    if photoLoadFailed {
                        Text("写真を読み込めませんでした。別の写真を選んでみてください。")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Text("一言だけ、写真だけでも保存できます。両方空で保存すると、その日の一言と写真は消えます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if hadEntry {
                    Section {
                        Button("この日の一言と写真を削除", role: .destructive) {
                            showingDeleteConfirm = true
                        }
                    }
                }
            }
            .navigationTitle("今日の一言＋写真")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(memoText.trimmingCharacters(in: .whitespacesAndNewlines),
                               photoData)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .confirmationDialog("この日の一言と写真を削除しますか？",
                                isPresented: $showingDeleteConfirm,
                                titleVisibility: .visible) {
                Button("削除", role: .destructive) {
                    onDelete()
                    dismiss()
                }
                Button("キャンセル", role: .cancel) {}
            }
        }
    }
}
