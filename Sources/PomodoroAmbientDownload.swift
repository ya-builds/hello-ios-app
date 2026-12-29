import Foundation

/// Downloaded ambient sound files for the Pomodoro focus
/// phase. The sounds are not bundled and not synthesised:
/// each kind is one 90-second loop file the user downloads
/// explicitly from the study-sites sounds folder, and only
/// a downloaded kind can be chosen or played. Nothing is
/// fetched or replaced automatically; re-downloading is
/// delete, then download again. The files live in
/// Application Support, are excluded from device backup,
/// and are never part of the app's own backup file, so a
/// restore on a device without the file turns the current
/// selection back to 「なし」 (presets keep their choice).
extension PomodoroAmbientSound {
    /// Distribution file name, nil for 「なし」. This mapping
    /// is the one place that ties a kind to its file; the
    /// download URL and the local file both derive from it.
    var downloadFileName: String? {
        switch self {
        case .none: return nil
        case .rain: return "rain.m4a"
        case .waves: return "waves.m4a"
        case .wind: return "wind.m4a"
        case .stream: return "stream.m4a"
        case .forest: return "forest.m4a"
        case .whiteNoise: return "white-noise.m4a"
        case .campfire: return "campfire.m4a"
        case .cafe: return "cafe.m4a"
        case .rainyCafe: return "rainy-cafe.m4a"
        case .library: return "library.m4a"
        case .livelyCafe: return "lively-cafe.m4a"
        }
    }

    /// Kinds that can be downloaded, in display order.
    static var downloadableCases: [PomodoroAmbientSound] {
        allCases.filter { $0.downloadFileName != nil }
    }
}

enum PomodoroAmbientDownloadStore {
    /// Fixed distribution folder. Each kind is a fixed file
    /// name under it, so no manifest fetch is needed and a
    /// replaced file on the server only reaches the device
    /// when the user deletes and downloads again.
    private static let baseURL = URL(
        string: "https://ya-builds.github.io/study-sites/sounds/")!

    private static var directory: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask).first!
        return base.appendingPathComponent(
            "PomodoroAmbientSounds", isDirectory: true)
    }

    static func localURL(
        for sound: PomodoroAmbientSound
    ) -> URL? {
        guard let fileName = sound.downloadFileName else {
            return nil
        }
        return directory.appendingPathComponent(fileName)
    }

    static func isDownloaded(
        _ sound: PomodoroAmbientSound
    ) -> Bool {
        guard let url = localURL(for: sound) else {
            return false
        }
        return FileManager.default.fileExists(
            atPath: url.path)
    }

    static func downloadedSounds() -> Set<PomodoroAmbientSound> {
        Set(PomodoroAmbientSound.downloadableCases.filter {
            isDownloaded($0)
        })
    }

    /// Downloads one kind and stores it as its local file.
    /// Only called from the download icon; nothing calls
    /// this automatically.
    static func download(
        _ sound: PomodoroAmbientSound
    ) async throws {
        guard let fileName = sound.downloadFileName,
              let destination = localURL(for: sound)
        else { return }
        let remote = baseURL.appendingPathComponent(fileName)
        let (temporary, response) = try await URLSession.shared
            .download(from: remote)
        guard let http = response as? HTTPURLResponse,
              http.statusCode == 200 else {
            try? FileManager.default.removeItem(at: temporary)
            throw URLError(.badServerResponse)
        }
        let manager = FileManager.default
        try manager.createDirectory(
            at: directory, withIntermediateDirectories: true)
        if manager.fileExists(atPath: destination.path) {
            try manager.removeItem(at: destination)
        }
        try manager.moveItem(at: temporary, to: destination)
        // Re-downloadable at any time, so keep the files out
        // of the device backup as well as the app backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var stored = destination
        try? stored.setResourceValues(values)
    }

    static func delete(_ sound: PomodoroAmbientSound) {
        guard let url = localURL(for: sound) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
