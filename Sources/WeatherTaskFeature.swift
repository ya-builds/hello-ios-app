import SwiftUI
import CoreLocation

// MARK: - Weather tasks (umbrella)

enum WeatherTaskKind: String, Codable, CaseIterable, Equatable {
    case umbrella

    var title: String { "傘を持っていく" }
}

/// One of the four six-hour bands the JMA publishes rain
/// probabilities for. The user picks which bands count when
/// deciding whether to create the umbrella task, so rain that
/// only falls overnight need not create one.
enum WeatherTimeBand: Int, Codable, CaseIterable, Identifiable, Equatable {
    case midnight = 0
    case morning = 6
    case afternoon = 12
    case evening = 18

    var id: Int { rawValue }
    var startHour: Int { rawValue }
    var label: String { "\(rawValue)〜\(rawValue + 6)時" }

    /// The bands a state without this setting starts with:
    /// everything except the overnight band. The same for
    /// everyone; there is no separate handling for existing
    /// users.
    static let initialSelection: [WeatherTimeBand] = [
        .morning, .afternoon, .evening,
    ]

    static func band(forHour hour: Int) -> WeatherTimeBand? {
        WeatherTimeBand(rawValue: (hour / 6) * 6)
    }
}

enum WeatherLocationSource: String, Codable, CaseIterable, Identifiable, Equatable {
    case current
    case city

    var id: String { rawValue }
    var label: String { self == .current ? "現在地" : "市区町村" }
}

/// One registered place. The current location is one entry in the
/// same list as the registered cities, so the two can be combined
/// and ordered together. Places are checked in list order: the
/// first (top) place whose forecast matches a task kind is the one
/// named in that task's title.
struct WeatherPlace: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// True for the current-location entry (at most one in the list).
    /// Its coordinates are fetched at check time and never stored.
    var isCurrentLocation: Bool = false
    /// What the user typed, e.g. "埼玉県富士見市".
    var inputName: String
    /// Display name with prefecture, e.g. "埼玉県 富士見市".
    var resolvedName: String?
    /// Short name used in task titles, e.g. "富士見市".
    var shortName: String?
    var latitude: Double?
    var longitude: Double?

    var displayName: String { isCurrentLocation ? "現在地" : (resolvedName ?? inputName) }
    var titleName: String { shortName ?? resolvedName ?? inputName }

    static var currentLocation: WeatherPlace {
        WeatherPlace(inputName: "現在地", isCurrentLocation: true)
    }
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init(id: UUID = UUID(), inputName: String, resolvedName: String? = nil,
         shortName: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
         isCurrentLocation: Bool = false) {
        self.id = id
        self.isCurrentLocation = isCurrentLocation
        self.inputName = inputName
        self.resolvedName = resolvedName
        self.shortName = shortName
        self.latitude = latitude
        self.longitude = longitude
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        isCurrentLocation = try container.decodeIfPresent(Bool.self, forKey: .isCurrentLocation) ?? false
        inputName = try container.decodeIfPresent(String.self, forKey: .inputName) ?? ""
        resolvedName = try container.decodeIfPresent(String.self, forKey: .resolvedName)
        shortName = try container.decodeIfPresent(String.self, forKey: .shortName)
        latitude = try container.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try container.decodeIfPresent(Double.self, forKey: .longitude)
    }
}

/// A geocoding candidate shown for the user to pick from, with the
/// prefecture included so same-name places can be told apart.
struct WeatherPlaceCandidate: Equatable, Identifiable {
    var displayName: String
    var shortName: String
    var latitude: Double
    var longitude: Double
    var id: String { "\(displayName)|\(latitude)|\(longitude)" }
}

struct WeatherTaskState: Codable, Equatable {
    var enabled: Bool = false
    var source: WeatherLocationSource = .current
    var cityName: String = ""
    /// Cached coordinates for `cityName`, so the geocoding lookup
    /// only runs when the registered name changes.
    var cityLatitude: Double?
    var cityLongitude: Double?
    var resolvedCityName: String?
    /// Registered places in priority order (top first), including
    /// the current-location entry when the user added it. The
    /// legacy `source` and single-city fields above mirror the list
    /// so older backups and older app versions keep working.
    var places: [WeatherPlace] = []
    /// True once `places` is the unified list (current location and
    /// cities together). Older states without this flag are migrated
    /// from `source`: current becomes a one-item current-location
    /// list, city keeps its registered places as they are.
    var locationListUnified: Bool = false
    /// "2026-12-24|umbrella" keys for days a weather task was
    /// already created (or already existed). A recorded day is
    /// never created again, even after the task is completed,
    /// skipped or deleted.
    var createdRecordKeys: [String] = []
    /// Logical day key of the last successful forecast check.
    var lastCheckedDayKey: String?
    var lastSummary: String?
    /// Start time for the created task. Off by default (including
    /// older backups without these fields, which used to get 7:00).
    var startTimeEnabled: Bool = false
    var startHour: Int = 7
    var startMinute: Int = 0
    /// Task tags for the created task, in tag-list
    /// order; empty means タグなし. Nil only in a state
    /// saved before multiple tags, where it meant
    /// 「一番上のタスクタグ」: it is converted once, to
    /// the first task tag at that moment, and never
    /// follows later reordering. `taskTag` mirrors the
    /// first tag for older versions.
    var taskTags: [String]?
    var taskTag: String?
    /// Time bands whose rain probability counts. Never empty:
    /// the last selected band cannot be deselected, because
    /// selecting none would mean the same as turning the
    /// feature off.
    var targetTimeBands: [WeatherTimeBand] =
        WeatherTimeBand.initialSelection
    /// Rain probability (%) at or above which an umbrella
    /// task is made, judged on the highest value among
    /// the selected target time bands. The same initial
    /// value for everyone; 0% is not offered, because it
    /// would create the task even with no rain expected.
    var rainProbabilityThreshold: Int =
        Self.initialRainProbabilityThreshold

    static let initialRainProbabilityThreshold = 50
    static let rainProbabilityThresholdChoices =
        Array(stride(from: 10, through: 100, by: 10))

    init() {
        // The state an existing install that never stored
        // this setting keeps: the current location alone,
        // matching the old default source.
        places = [.currentLocation]
        locationListUnified = true
    }

    /// The initial state for a new install, a settings
    /// reset and a backup without weather settings: off,
    /// with no places registered. The list is already the
    /// unified form, so the legacy migration in
    /// `normalised` never brings the current location back.
    static var initial: WeatherTaskState {
        var state = WeatherTaskState()
        state.taskTags = []
        state.places = []
        state.source = .city
        state.locationListUnified = true
        return state
    }

    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        source = try container.decodeIfPresent(WeatherLocationSource.self, forKey: .source) ?? .current
        cityName = try container.decodeIfPresent(String.self, forKey: .cityName) ?? ""
        cityLatitude = try container.decodeIfPresent(Double.self, forKey: .cityLatitude)
        cityLongitude = try container.decodeIfPresent(Double.self, forKey: .cityLongitude)
        resolvedCityName = try container.decodeIfPresent(String.self, forKey: .resolvedCityName)
        places = try container.decodeIfPresent([WeatherPlace].self, forKey: .places) ?? []
        locationListUnified = try container.decodeIfPresent(Bool.self, forKey: .locationListUnified) ?? false
        createdRecordKeys = try container.decodeIfPresent([String].self, forKey: .createdRecordKeys) ?? []
        lastCheckedDayKey = try container.decodeIfPresent(String.self, forKey: .lastCheckedDayKey)
        lastSummary = try container.decodeIfPresent(String.self, forKey: .lastSummary)
        startTimeEnabled = try container.decodeIfPresent(Bool.self, forKey: .startTimeEnabled) ?? false
        startHour = container.tolerantInt(
            forKey: .startHour, default: 7,
            label: "天気で作成するタスクの開始時", range: 0...23)
        startMinute = container.tolerantInt(
            forKey: .startMinute, default: 0,
            label: "天気で作成するタスクの開始分", range: 0...59)
        let legacyTaskTag = try container.decodeIfPresent(
            String.self, forKey: .taskTag)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let decodedTags = try container.decodeIfPresent(
            [String].self, forKey: .taskTags) {
            taskTags = TaskTags.normalized(decodedTags)
            taskTag = taskTags?.first
        } else if let legacyTaskTag, !legacyTaskTag.isEmpty {
            // A specific tag was chosen: that one tag,
            // selected.
            taskTags = [legacyTaskTag]
            taskTag = legacyTaskTag
        } else {
            // 「一番上のタスクタグ」: converted once the
            // current tag order is known.
            taskTags = nil
            taskTag = nil
        }
        // A state or backup without this field starts from
        // the same initial selection as everyone else.
        targetTimeBands = try container.decodeIfPresent(
            [WeatherTimeBand].self, forKey: .targetTimeBands)
            ?? WeatherTimeBand.initialSelection
        // A state or backup without this field starts
        // from the same initial value as everyone else.
        rainProbabilityThreshold = container.tolerantInt(
            forKey: .rainProbabilityThreshold,
            default: Self.initialRainProbabilityThreshold,
            label: "傘タスクを作る降水確率", range: 10...100)
    }
}

/// One-shot location fetcher. It never tracks continuously: each
/// request asks for a single coarse location and stops.
final class OneShotLocationFetcher: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocationCoordinate2D?, Never>?
    private var waitingForAuthorization = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var authorizationStatus: CLAuthorizationStatus {
        manager.authorizationStatus
    }

    /// Requests permission only when `askPermission` is true (the
    /// user just turned the feature on or tapped the button).
    /// Otherwise a missing permission simply returns nil.
    func fetch(askPermission: Bool) async -> CLLocationCoordinate2D? {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            break
        case .notDetermined where askPermission:
            waitingForAuthorization = true
            manager.requestWhenInUseAuthorization()
            return await waitForResult()
        default:
            return nil
        }
        manager.requestLocation()
        return await waitForResult()
    }

    private func waitForResult() async -> CLLocationCoordinate2D? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            // Never hang the morning check on a slow location fix.
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                self?.finish(nil)
            }
        }
    }

    private func finish(_ coordinate: CLLocationCoordinate2D?) {
        waitingForAuthorization = false
        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume(returning: coordinate)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard waitingForAuthorization else { return }
        waitingForAuthorization = false
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .notDetermined:
            break
        default:
            finish(nil)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(locations.last?.coordinate)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil)
    }
}

@MainActor
final class WeatherTaskStore: ObservableObject {
    @Published private(set) var state = WeatherTaskState()
    @Published private(set) var statusText: String?
    @Published private(set) var isChecking = false
    /// Reason code for the latest check, for the background
    /// diagnostic log. Codes only: no place names.
    private(set) var lastCheckDiagnosticCode = "未実行"
    /// Screen or batch parameters for the fetch in flight.
    private var currentUpdateMode: UpdateMode = .screen
    @Published private(set) var locationPermissionNeeded = false
    /// Candidates waiting for the user to pick one in settings.
    @Published private(set) var candidates: [WeatherPlaceCandidate] = []
    @Published private(set) var isSearchingPlaces = false
    private var candidateInputName = ""
    /// When set, picking a candidate replaces this place (used when
    /// a registered place could not be resolved unambiguously)
    /// instead of appending a new one.
    private var candidateReplacementID: UUID?
    /// Bumped whenever a setting that affects the check
    /// changes. A check that started under an older
    /// generation discards its result instead of creating
    /// a task from settings the user has already changed,
    /// and the queued recheck below runs with the latest
    /// settings.
    private var settingsGeneration = 0
    private var pendingRecheck: (
        generation: Int, askLocationPermission: Bool)?

    private let locationFetcher = OneShotLocationFetcher()
    private var stateKey: String { AppSettings.key(.weatherTasks) }

    /// New-install seed, called only for a genuine first
    /// launch: stores the initial state (no places),
    /// unless a state is already stored.
    static func seedNewInstallInitial(
        defaults: UserDefaults = .standard
    ) {
        let key = AppSettings.key(.weatherTasks)
        guard defaults.object(forKey: key) == nil else { return }
        StoredJSON.save(
            WeatherTaskState.initial, key: key,
            defaults: defaults)
    }

    init() {
        if let decoded = StoredJSON.load(
            WeatherTaskState.self, key: stateKey,
            defaults: .standard) {
            state = Self.normalised(decoded)
        }
        statusText = state.lastSummary
        refreshPermissionFlag()
    }

    var enabled: Bool { state.enabled }
    var places: [WeatherPlace] { state.places }
    var includesCurrentLocation: Bool { state.places.contains { $0.isCurrentLocation } }
    var startTimeEnabled: Bool { state.startTimeEnabled }
    var startHour: Int { state.startHour }
    var startMinute: Int { state.startMinute }
    /// The chosen tags; empty before the one-time
    /// legacy conversion has run and for タグなし.
    var taskTags: [String] { state.taskTags ?? [] }
    var targetTimeBands: [WeatherTimeBand] { state.targetTimeBands }
    var rainProbabilityThreshold: Int {
        state.rainProbabilityThreshold
    }

    /// Selects or deselects one target time band. The last
    /// selected band cannot be deselected. Returns true
    /// when the selection actually changed, so the caller
    /// can recheck today's forecast.
    @discardableResult
    func setTargetTimeBand(
        _ band: WeatherTimeBand, selected: Bool
    ) -> Bool {
        var bands = state.targetTimeBands
        if selected {
            guard !bands.contains(band) else { return false }
            bands.append(band)
        } else {
            guard bands.count > 1,
                  bands.contains(band) else { return false }
            bands.removeAll { $0 == band }
        }
        state.targetTimeBands = bands.sorted {
            $0.rawValue < $1.rawValue
        }
        settingsGeneration += 1
        state.lastCheckedDayKey = nil
        save()
        return true
    }

    /// Sets the rain probability at or above which an
    /// umbrella task is made. Only the offered choices
    /// (10% steps from 10% to 100%) are accepted.
    /// Returns true when the value actually changed, so
    /// the caller can recheck today's forecast through
    /// the same entrance as a target-band change.
    @discardableResult
    func setRainProbabilityThreshold(_ threshold: Int) -> Bool {
        guard WeatherTaskState
                .rainProbabilityThresholdChoices
                .contains(threshold),
              state.rainProbabilityThreshold != threshold
        else { return false }
        state.rainProbabilityThreshold = threshold
        settingsGeneration += 1
        state.lastCheckedDayKey = nil
        save()
        return true
    }

    func setStartTime(enabled: Bool, hour: Int, minute: Int) {
        state.startTimeEnabled = enabled
        state.startHour = min(max(hour, 0), 23)
        state.startMinute = min(max(minute, 0), 59)
        save()
    }

    func setTaskTags(_ tags: [String]) {
        state.taskTags = TaskTags.normalized(tags)
        state.taskTag = state.taskTags?.first
        save()
    }

    /// One-time conversion of the old 「一番上のタスク
    /// タグ」 choice: the first task tag right now
    /// becomes the one selected tag, keeping how the
    /// created task came out; later reordering does not
    /// change it. No task tag at all converts to
    /// タグなし, without creating a tag.
    func convertLegacyTaskTagIfNeeded(
        taskTagsInOrder: [String]
    ) {
        guard state.taskTags == nil else { return }
        state.taskTags = taskTagsInOrder.first.map { [$0] } ?? []
        state.taskTag = state.taskTags?.first
        save()
    }

    /// A tag deleted or turned into a normal tag comes
    /// off the selection alone; the rest stay, and none
    /// left means タグなし.
    func removeTaskTag(_ tag: String) {
        guard let tags = state.taskTags,
              tags.contains(tag) else { return }
        state.taskTags = TaskTags.removing([tag], from: tags)
        state.taskTag = state.taskTags?.first
        save()
    }

    /// Renaming (or merging) a tag follows in the
    /// selection, without duplicates.
    func renameTaskTag(_ old: String, to new: String) {
        guard let tags = state.taskTags,
              tags.contains(old) else { return }
        state.taskTags = TaskTags.replacing(
            old, with: new, in: tags)
        state.taskTag = state.taskTags?.first
        save()
    }

    /// After a restore, tags that are no longer task
    /// tags there come off the selection alone.
    func pruneTaskTags(keeping taskTagsInOrder: [String]) {
        convertLegacyTaskTagIfNeeded(
            taskTagsInOrder: taskTagsInOrder)
        guard let tags = state.taskTags else { return }
        let kept = TaskTags.ordered(
            tags.filter { taskTagsInOrder.contains($0) },
            by: taskTagsInOrder)
        guard kept != tags else { return }
        state.taskTags = kept
        state.taskTag = kept.first
        save()
    }

    private static func normalised(_ input: WeatherTaskState) -> WeatherTaskState {
        var state = input
        state.taskTags = state.taskTags.map {
            TaskTags.normalized($0)
        }
        state.taskTag = state.taskTags?.first
        state.cityName = state.cityName.trimmingCharacters(in: .whitespacesAndNewlines)
        if state.cityLatitude == nil || state.cityLongitude == nil {
            state.cityLatitude = nil
            state.cityLongitude = nil
            state.resolvedCityName = nil
        }
        if !state.locationListUnified {
            // Migrate the old single-choice source to the unified
            // list: current becomes a one-item current-location
            // list; city keeps its registered places (migrating the
            // legacy single city first) without the current location.
            if state.source == .current {
                state.places = [.currentLocation]
            } else if state.places.isEmpty && !state.cityName.isEmpty {
                state.places = [WeatherPlace(
                    inputName: state.cityName,
                    resolvedName: state.resolvedCityName,
                    shortName: state.resolvedCityName.map { $0.split(separator: " ").last.map(String.init) ?? $0 },
                    latitude: state.cityLatitude,
                    longitude: state.cityLongitude)]
            }
            state.locationListUnified = true
        }
        var seenCurrentLocation = false
        state.places = state.places.compactMap { place in
            var place = place
            if place.isCurrentLocation {
                // At most one current-location entry, and its
                // coordinates are never stored.
                guard !seenCurrentLocation else { return nil }
                seenCurrentLocation = true
                place.inputName = "現在地"
                place.resolvedName = nil
                place.shortName = nil
                place.latitude = nil
                place.longitude = nil
                return place
            }
            place.inputName = place.inputName.trimmingCharacters(in: .whitespacesAndNewlines)
            if place.inputName.isEmpty && (place.resolvedName ?? "").isEmpty { return nil }
            if place.latitude == nil || place.longitude == nil {
                place.latitude = nil
                place.longitude = nil
            }
            return place
        }
        // Mirror the list into the legacy fields for older versions:
        // a list of only the current location reads as the old
        // current source; anything else reads as the city source
        // with the first registered city mirrored.
        state.source = state.places.count == 1 && state.places[0].isCurrentLocation
            ? .current : .city
        if let firstCity = state.places.first(where: { !$0.isCurrentLocation }) {
            state.cityName = firstCity.inputName
            state.cityLatitude = firstCity.latitude
            state.cityLongitude = firstCity.longitude
            state.resolvedCityName = firstCity.resolvedName
        } else {
            state.cityName = ""
            state.cityLatitude = nil
            state.cityLongitude = nil
            state.resolvedCityName = nil
        }
        // One entry per band, in time order. An empty
        // selection (only possible from damaged data, since
        // the settings screen cannot produce one) returns
        // to the initial selection rather than meaning
        // "on, but never create".
        var seenBands = Set<WeatherTimeBand>()
        state.targetTimeBands = state.targetTimeBands
            .filter { seenBands.insert($0).inserted }
            .sorted { $0.rawValue < $1.rawValue }
        if state.targetTimeBands.isEmpty {
            state.targetTimeBands =
                WeatherTimeBand.initialSelection
        }
        // Only the offered choices are valid. Anything
        // else can only come from damaged data, since
        // the settings screen offers nothing else, and
        // returns to the initial value.
        if !WeatherTaskState
            .rainProbabilityThresholdChoices
            .contains(state.rainProbabilityThreshold) {
            state.rainProbabilityThreshold =
                WeatherTaskState
                    .initialRainProbabilityThreshold
        }
        // Keep roughly the last three months of creation records.
        let cutoff = dayKey(Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date())
        state.createdRecordKeys = Array(Set(state.createdRecordKeys))
            .filter { $0 >= cutoff }
            .sorted()
        return state
    }

    private func save() {
        StoredJSON.save(state, key: stateKey, defaults: .standard)
    }

    static func dayKey(_ logicalDay: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: logicalDay)
    }

    private func refreshPermissionFlag() {
        locationPermissionNeeded = state.enabled
            && includesCurrentLocation
            && locationFetcher.authorizationStatus != .authorizedWhenInUse
            && locationFetcher.authorizationStatus != .authorizedAlways
    }

    // MARK: Backup

    func exportState() -> WeatherTaskState { state }

    /// A missing state (older backup) returns to the
    /// initial state: off, with no places.
    /// Creation records already on this device are always kept, so
    /// restoring a backup can never create the same day's task twice.
    /// An imported "on" state never asks for location permission by
    /// itself; the settings button does that.
    func importState(_ imported: WeatherTaskState?) {
        let keptRecords = Set(state.createdRecordKeys)
        var next = Self.normalised(
            imported ?? WeatherTaskState.initial)
        next.createdRecordKeys = Array(keptRecords.union(next.createdRecordKeys)).sorted()
        // Let the next morning check run for the imported settings.
        next.lastCheckedDayKey = nil
        settingsGeneration += 1
        state = next
        statusText = state.lastSummary
        refreshPermissionFlag()
        save()
    }

    func resetSettings() {
        var next = WeatherTaskState.initial
        next.createdRecordKeys = state.createdRecordKeys
        settingsGeneration += 1
        state = next
        statusText = nil
        refreshPermissionFlag()
        save()
    }

    // MARK: Settings changes

    func setEnabled(_ on: Bool) {
        settingsGeneration += 1
        state.enabled = on
        if on {
            // Check right away when turned on, whatever the time.
            state.lastCheckedDayKey = nil
        }
        refreshPermissionFlag()
        save()
    }

    /// Adds the current location to the bottom of the priority
    /// list. It can be moved up or removed like any other place.
    func addCurrentLocation() {
        guard !includesCurrentLocation else { return }
        state.places.append(.currentLocation)
        state = Self.normalised(state)
        settingsGeneration += 1
        state.lastCheckedDayKey = nil
        refreshPermissionFlag()
        save()
    }

    /// Searches for places matching the typed text. The text may
    /// start with a prefecture ("埼玉県富士見市", "埼玉県 富士見市")
    /// and may end with 市・区・町・村; both are handled so the
    /// geocoding lookup hits. Results are published as `candidates`
    /// for the user to pick from.
    func searchPlaces(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSearchingPlaces else { return }
        currentUpdateMode = .screen
        isSearchingPlaces = true
        defer { isSearchingPlaces = false }
        candidateInputName = trimmed
        candidateReplacementID = nil
        candidates = await geocodeCandidates(input: trimmed)
        if candidates.isEmpty {
            statusText = "「\(trimmed)」の場所が見つかりませんでした"
        }
    }

    /// Adds the picked candidate as a new place (at the bottom of
    /// the priority list), or replaces the unresolved place that
    /// the candidates were shown for.
    func selectCandidate(_ candidate: WeatherPlaceCandidate) {
        let place = WeatherPlace(
            inputName: candidateInputName.isEmpty ? candidate.displayName : candidateInputName,
            resolvedName: candidate.displayName,
            shortName: candidate.shortName,
            latitude: candidate.latitude,
            longitude: candidate.longitude)
        if let replacementID = candidateReplacementID,
           let index = state.places.firstIndex(where: { $0.id == replacementID }) {
            var replaced = place
            replaced.id = replacementID
            state.places[index] = replaced
        } else if !state.places.contains(where: {
            $0.latitude == candidate.latitude && $0.longitude == candidate.longitude
        }) {
            state.places.append(place)
        }
        candidates = []
        candidateReplacementID = nil
        state = Self.normalised(state)
        settingsGeneration += 1
        state.lastCheckedDayKey = nil
        statusText = nil
        save()
    }

    func removePlace(id: UUID) {
        state.places.removeAll { $0.id == id }
        state = Self.normalised(state)
        settingsGeneration += 1
        state.lastCheckedDayKey = nil
        refreshPermissionFlag()
        save()
    }

    /// Moves a place one step up (-1) or down (+1) in priority.
    func movePlace(id: UUID, offset: Int) {
        guard let index = state.places.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard state.places.indices.contains(target) else { return }
        state.places.swapAt(index, target)
        state = Self.normalised(state)
        settingsGeneration += 1
        state.lastCheckedDayKey = nil
        save()
    }

    // MARK: Checking

    /// One day's forecast, reduced to the rain probability
    /// of each selected target time band. Both sources
    /// (JMA and the Open-Meteo fallback) produce this same
    /// shape, so the decision, the task title and the memo
    /// all read from the one set of band values.
    private struct DailyForecast {
        /// Selected bands that the forecast covers, in
        /// time order. A band the forecast no longer
        /// covers (for example a morning band in an
        /// evening report) is simply absent.
        var bandProbabilities: [(
            band: WeatherTimeBand, probability: Int)]
        var lowTemperature: Double?
        var highTemperature: Double?
        /// 出典: "気象庁" or "Open-Meteo" (fallback only).
        var sourceName: String = "Open-Meteo"

        var maxRainProbability: Int? {
            bandProbabilities.map(\.probability).max()
        }

        func kinds(
            rainProbabilityThreshold: Int
        ) -> [WeatherTaskKind] {
            var result: [WeatherTaskKind] = []
            if let maxRainProbability,
               maxRainProbability
                >= rainProbabilityThreshold {
                result.append(.umbrella)
            }
            return result
        }

        var memoText: String {
            var parts = bandProbabilities.map {
                "\($0.band.label)\($0.probability)%"
            }
            if let lowTemperature, let highTemperature {
                parts.append("最低\(Int(lowTemperature.rounded()))℃／最高\(Int(highTemperature.rounded()))℃")
            }
            if !parts.isEmpty { parts.append(sourceName) }
            return parts.joined(separator: "・")
        }
    }

    /// Checks today's forecast and creates any missing weather
    /// tasks through `createTask`, which returns true when the task
    /// exists afterwards (created now or already there). Returns
    /// small messages for tasks created by this check.
    ///
    /// The regular (non-forced) check runs once per logical day and
    /// only in the morning, when the app is opened. Turning the
    /// feature on, changing the place, or tapping the settings
    /// button forces a check right away. A failed forecast creates
    /// nothing and is retried on the next open.
    func check(
        boundary: DayBoundary, force: Bool = false,
        askLocationPermission: Bool = false,
        fromBackgroundShortcut: Bool = false,
        diagnostic: BackgroundDiagnosticRun? = nil,
        createTask: (WeatherTaskKind, Date, String, String) -> Bool
    ) async -> [String] {
        if isChecking {
            // A forced recheck that arrives while a check
            // is running (the user is changing the places
            // or the target time bands in settings) is
            // queued instead of dropped. Only the latest
            // queued state runs, after the running check
            // discards its now-stale result.
            if force, state.enabled {
                pendingRecheck = (
                    generation: settingsGeneration,
                    askLocationPermission:
                        (pendingRecheck?.askLocationPermission
                            ?? false)
                        || askLocationPermission)
            }
            lastCheckDiagnosticCode = "実行中"
            diagnostic?.skip(
                stage: "天気", reason: lastCheckDiagnosticCode)
            return []
        }
        guard state.enabled else {
            diagnostic?.stage("天気", result: "開始")
            lastCheckDiagnosticCode = "機能オフ"
            diagnostic?.skip(
                stage: "天気", reason: lastCheckDiagnosticCode)
            return []
        }
        isChecking = true
        defer { isChecking = false }
        var force = force
        var askLocationPermission = askLocationPermission
        var messages: [String] = []
        while true {
            let generation = settingsGeneration
            messages = await performCheck(
                generation: generation,
                boundary: boundary, force: force,
                askLocationPermission: askLocationPermission,
                fromBackgroundShortcut: fromBackgroundShortcut,
                diagnostic: diagnostic,
                createTask: createTask)
            guard let pending = pendingRecheck else { break }
            pendingRecheck = nil
            // Rerun only when the settings changed during
            // the check that just finished; a queued
            // recheck for the same settings is already
            // covered by it.
            guard pending.generation != generation,
                  state.enabled else { break }
            force = true
            askLocationPermission =
                pending.askLocationPermission
        }
        return messages
    }

    private func performCheck(
        generation: Int,
        boundary: DayBoundary, force: Bool,
        askLocationPermission: Bool,
        fromBackgroundShortcut: Bool,
        diagnostic: BackgroundDiagnosticRun?,
        createTask: (WeatherTaskKind, Date, String, String) -> Bool
    ) async -> [String] {
        diagnostic?.stage("天気", result: "開始")
        currentUpdateMode = fromBackgroundShortcut ? .batch : .screen
        let today = boundary.logicalDate(for: Date())
        let todayKey = Self.dayKey(today)
        if !force {
            guard state.lastCheckedDayKey != todayKey else {
                lastCheckDiagnosticCode = "確認済み"
                diagnostic?.skip(
                    stage: "天気", reason: lastCheckDiagnosticCode)
                return []
            }
            // Morning only when the app is opened: an umbrella task
            // first appearing in the evening would not help anyone.
            // The day-rollover Shortcut runs at the user's chosen
            // time (just after the day boundary), so it checks
            // whenever it runs. Either way it is once per day, and
            // a failed location/forecast fetch does not mark the
            // day checked.
            guard fromBackgroundShortcut
                    || Calendar.current.component(.hour, from: Date()) < 12
            else {
                lastCheckDiagnosticCode = "午前でない"
                diagnostic?.skip(
                    stage: "天気", reason: lastCheckDiagnosticCode)
                return []
            }
        }
        // Forecasts in priority order (top place first). The
        // current location is one entry in the same list; when it
        // cannot be fetched (no permission, no fix) only that entry
        // is skipped and the next place is checked. The location is
        // fetched once, at check time only.
        var checked: [(placeName: String, titleName: String?, forecast: DailyForecast)] = []
        var anyFailure = false
        guard !state.places.isEmpty else {
            statusText = "場所を登録してください"
            lastCheckDiagnosticCode = "場所未登録"
            diagnostic?.skip(
                stage: "天気", reason: lastCheckDiagnosticCode)
            return []
        }
        statusText = nil
        let places = state.places
        let targetTimeBands = state.targetTimeBands
        let rainProbabilityThreshold =
            state.rainProbabilityThreshold
        for place in places {
            var resolvedPlace = place
            let coordinate: CLLocationCoordinate2D?
            if place.isCurrentLocation {
                coordinate = await resolveCurrentCoordinate(askPermission: askLocationPermission)
            } else if let resolved = await resolvePlace(place) {
                resolvedPlace = resolved
                coordinate = resolved.coordinate
            } else {
                coordinate = nil
            }
            guard let coordinate,
                  let forecast = await fetchForecast(
                        place: resolvedPlace,
                        coordinate: coordinate,
                        logicalDayKey: todayKey,
                        targetTimeBands: targetTimeBands)
            else {
                anyFailure = true
                continue
            }
            checked.append((resolvedPlace.displayName,
                            resolvedPlace.isCurrentLocation ? nil : resolvedPlace.titleName,
                            forecast))
        }
        // The settings changed while fetching: discard
        // this result whole, so no task is created and no
        // summary is shown from the old settings. The
        // queued recheck runs with the latest settings.
        guard generation == settingsGeneration else {
            return []
        }
        if checked.isEmpty {
            // Nothing could be checked: do not mark the day done,
            // so the next open retries.
            if statusText == nil { statusText = "天気予報を取得できませんでした" }
            lastCheckDiagnosticCode = "取得失敗"
            diagnostic?.fail(
                stage: "天気", reason: lastCheckDiagnosticCode,
                counts: "場所=\(state.places.count) 作成=0")
            refreshPermissionFlag()
            return []
        }

        var messages: [String] = []
        var records = Set(state.createdRecordKeys)
        for kind in WeatherTaskKind.allCases {
            // The topmost place whose forecast matches names the task.
            let matching = checked.filter {
                $0.forecast.kinds(
                    rainProbabilityThreshold:
                        rainProbabilityThreshold)
                    .contains(kind)
            }
            guard let first = matching.first else { continue }
            let recordKey = "\(todayKey)|\(kind.rawValue)"
            guard !records.contains(recordKey) else { continue }
            // The title carries the highest rain
            // probability among the selected bands, so it
            // can be read without opening the task. The
            // per-band values stay in the memo.
            var titleDetails: [String] = []
            if let titleName = first.titleName {
                titleDetails.append(titleName)
            }
            if let maxRainProbability =
                first.forecast.maxRainProbability {
                titleDetails.append(
                    "降水確率\(maxRainProbability)%")
            }
            let title = titleDetails.isEmpty
                ? kind.title
                : "\(kind.title)（\(titleDetails.joined(separator: "・"))）"
            let memo = matching.map { entry in
                entry.forecast.memoText.isEmpty
                    ? entry.placeName
                    : "\(entry.placeName)：\(entry.forecast.memoText)"
            }.joined(separator: "\n")
            if createTask(kind, today, memo, title) {
                records.insert(recordKey)
                messages.append("天気でタスクを作成しました：\(title)")
            }
        }
        state.createdRecordKeys = Array(records).sorted()
        // If some place could not be checked, retry on the next
        // open instead of marking the day done.
        if !anyFailure {
            state.lastCheckedDayKey = todayKey
        }
        let summary = checked.map { entry in
            entry.forecast.memoText.isEmpty
                ? "\(entry.placeName)の今日の予報を確認しました"
                : "\(entry.placeName)：\(entry.forecast.memoText)"
        }.joined(separator: "／")
        state.lastSummary = summary
        statusText = summary
        lastCheckDiagnosticCode = anyFailure
            ? "一部取得失敗" : "成功"
        diagnostic?.stage(
            "天気",
            result: anyFailure ? "失敗" : "成功",
            reason: lastCheckDiagnosticCode,
            counts: "場所=\(state.places.count)"
                + " 確認=\(checked.count) 作成=\(messages.count)")
        refreshPermissionFlag()
        save()
        return messages
    }

    private func resolveCurrentCoordinate(askPermission: Bool) async -> CLLocationCoordinate2D? {
        let coordinate = await locationFetcher.fetch(askPermission: askPermission)
        if coordinate == nil {
            statusText = locationFetcher.authorizationStatus == .denied
                || locationFetcher.authorizationStatus == .restricted
                ? "現在地の許可がありません。設定アプリで許可してください"
                : "現在地を取得できませんでした"
        }
        return coordinate
    }

    /// Resolves one registered place to coordinates, geocoding and
    /// caching when needed. When several same-name candidates match
    /// and none is clearly the one, nothing is guessed: the
    /// candidates are published for the user to pick in settings.
    private func resolvePlace(_ place: WeatherPlace) async -> WeatherPlace? {
        if place.coordinate != nil { return place }
        let found = await geocodeCandidates(input: place.inputName)
        guard let first = found.first else {
            statusText = "「\(place.inputName)」の場所が見つかりませんでした"
            return nil
        }
        // A single candidate, or one clearly ahead of the rest
        // (exact city match), is used as-is.
        let clearWinner = found.count == 1
            || (first.shortName == Self.strippedCityName(place.inputName)
                || first.displayName.hasSuffix(Self.strippedCityName(place.inputName)))
            && found.dropFirst().allSatisfy { $0.shortName != first.shortName }
        guard clearWinner else {
            candidateInputName = place.inputName
            candidateReplacementID = place.id
            candidates = found
            statusText = "「\(place.inputName)」は候補が複数あります。設定で選んでください"
            return nil
        }
        var resolved = place
        resolved.resolvedName = first.displayName
        resolved.shortName = first.shortName
        resolved.latitude = first.latitude
        resolved.longitude = first.longitude
        if let index = state.places.firstIndex(where: { $0.id == place.id }) {
            state.places[index] = resolved
            state = Self.normalised(state)
            save()
        }
        return resolved
    }

    // MARK: Geocoding

    private static let prefectures = [
        "北海道", "青森県", "岩手県", "宮城県", "秋田県", "山形県", "福島県",
        "茨城県", "栃木県", "群馬県", "埼玉県", "千葉県", "東京都", "神奈川県",
        "新潟県", "富山県", "石川県", "福井県", "山梨県", "長野県", "岐阜県",
        "静岡県", "愛知県", "三重県", "滋賀県", "京都府", "大阪府", "兵庫県",
        "奈良県", "和歌山県", "鳥取県", "島根県", "岡山県", "広島県", "山口県",
        "徳島県", "香川県", "愛媛県", "高知県", "福岡県", "佐賀県", "長崎県",
        "熊本県", "大分県", "宮崎県", "鹿児島県", "沖縄県",
    ]

    /// Splits typed text into an optional prefecture and the rest,
    /// accepting "埼玉県富士見市", "埼玉県 富士見市" and "埼玉 富士見".
    private static func parsePlaceInput(_ input: String) -> (prefecture: String?, city: String) {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefecture in prefectures {
            if text.hasPrefix(prefecture) {
                text = String(text.dropFirst(prefecture.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return (prefecture, text)
            }
            let short = String(prefecture.dropLast())
            if text.hasPrefix(short), text.count > short.count {
                let rest = String(text.dropFirst(short.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                // Only treat it as a prefecture when what follows
                // looks like a separate city name. ("大阪市" must
                // not split into 大阪府 + 市.)
                if rest.count >= 2 {
                    return (prefecture, rest)
                }
            }
        }
        return (nil, text)
    }

    /// "富士見市" -> "富士見". Open-Meteo often only hits the
    /// suffix-less form, while some cities only hit with the suffix,
    /// so both forms are searched.
    private static func strippedCityName(_ name: String) -> String {
        let parsed = parsePlaceInput(name)
        var city = parsed.city
        for suffix in ["市", "区", "町", "村"] where city.hasSuffix(suffix) && city.count > 1 {
            city = String(city.dropLast())
            break
        }
        return city
    }

    private struct GeocodeResult: Decodable {
        var name: String
        var latitude: Double
        var longitude: Double
        var countryCode: String?
        var admin1: String?
        var admin2: String?
        var admin3: String?
        var featureCode: String?
        var population: Int?

        enum CodingKeys: String, CodingKey {
            case name, latitude, longitude, admin1, admin2, admin3, population
            case countryCode = "country_code"
            case featureCode = "feature_code"
        }

        var displayName: String {
            var parts: [String] = []
            for part in [admin1, admin2, admin3] {
                if let part, !part.isEmpty, !parts.contains(part) {
                    parts.append(part)
                }
            }
            if parts.isEmpty { return name }
            if !parts.contains(where: { $0 == name || $0.hasPrefix(name) }) {
                parts.append(name)
            }
            return parts.joined(separator: " ")
        }

        var shortName: String {
            if admin2 == name || admin3 == name { return name }
            if let admin3, admin3.hasSuffix("町") || admin3.hasSuffix("村") { return admin3 }
            return admin2 ?? name
        }
    }

    private func geocodeCandidates(input: String) async -> [WeatherPlaceCandidate] {
        let parsed = Self.parsePlaceInput(input)
        let city = parsed.city.isEmpty ? input : parsed.city
        var queries: [String] = []
        for query in [city, Self.strippedCityName(city)] where !query.isEmpty && !queries.contains(query) {
            queries.append(query)
        }
        var results: [GeocodeResult] = []
        for query in queries {
            results.append(contentsOf: await geocodeSearch(name: query))
        }
        // Japanese places only; a named prefecture narrows the list.
        results = results.filter { $0.countryCode == "JP" }
        if let prefecture = parsed.prefecture {
            results = results.filter { $0.admin1 == prefecture }
        }
        let core = Self.strippedCityName(city)
        func score(_ result: GeocodeResult) -> Int {
            var value = 0
            if result.admin2 == city || result.admin3 == city || result.name == city { value += 100 }
            if result.name == core || result.admin2 == core + "市" || result.admin3 == core + "町" { value += 60 }
            switch result.featureCode {
            case "PPLC", "PPLA", "PPLA2": value += 30
            case "PPL": value += 10
            default: break
            }
            value += min((result.population ?? 0) / 100_000, 20)
            return value
        }
        var seen = Set<String>()
        return results
            .sorted { score($0) > score($1) }
            .compactMap { result in
                let candidate = WeatherPlaceCandidate(
                    displayName: result.displayName,
                    shortName: result.shortName,
                    latitude: result.latitude,
                    longitude: result.longitude)
                guard seen.insert(candidate.id).inserted else { return nil }
                return candidate
            }
            .prefix(10)
            .map { $0 }
    }

    private func geocodeSearch(name: String) async -> [GeocodeResult] {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "count", value: "10"),
            URLQueryItem(name: "language", value: "ja"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = components.url else { return [] }
        struct Response: Decodable {
            var results: [GeocodeResult]?
        }
        do {
            var request = URLRequest(url: url, timeoutInterval: TimeInterval(TimeoutSettingsStore.parameters(for: currentUpdateMode).weatherSeconds))
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await NetworkActivityCenter.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let decoded = try? JSONDecoder().decode(Response.self, from: data) else { return [] }
            return decoded.results ?? []
        } catch {
            return []
        }
    }

    /// 気象庁 first; Open-Meteo only when JMA cannot be fetched
    /// or the place cannot be mapped to a JMA region.
    private func fetchForecast(
        place: WeatherPlace,
        coordinate: CLLocationCoordinate2D,
        logicalDayKey: String,
        targetTimeBands: [WeatherTimeBand]
    ) async -> DailyForecast? {
        if let forecast = await fetchJMAForecast(
            place: place, coordinate: coordinate,
            logicalDayKey: logicalDayKey,
            targetTimeBands: targetTimeBands) {
            return forecast
        }
        return await fetchOpenMeteoForecast(
            coordinate: coordinate, logicalDayKey: logicalDayKey,
            targetTimeBands: targetTimeBands)
    }

    // MARK: 気象庁 forecast

    private struct JMAArea: Decodable {
        struct Node: Decodable {
            var name: String
            var parent: String?
        }
        var centers: [String: Node]
        var offices: [String: Node]
        var class10s: [String: Node]
        var class15s: [String: Node]
        var class20s: [String: Node]
    }

    private var cachedJMAArea: JMAArea?

    private func jmaArea() async -> JMAArea? {
        if let cachedJMAArea { return cachedJMAArea }
        guard let url = URL(string: "https://www.jma.go.jp/bosai/common/const/area.json") else { return nil }
        var request = URLRequest(
            url: url,
            timeoutInterval: TimeInterval(TimeoutSettingsStore.parameters(for: currentUpdateMode).weatherSeconds))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await NetworkActivityCenter.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(JMAArea.self, from: data)
        else { return nil }
        cachedJMAArea = decoded
        return decoded
    }

    /// Prefecture + municipality names for the JMA region lookup.
    /// Registered places use their registered/resolved names;
    /// the current location (and places without a prefecture in
    /// the name) are reverse-geocoded from the coordinate.
    private func placeNames(place: WeatherPlace,
                            coordinate: CLLocationCoordinate2D)
        async -> (prefecture: String?, municipalities: [String]) {
        var prefecture: String?
        var municipalities: [String] = []
        if !place.isCurrentLocation {
            for text in [place.resolvedName, place.inputName].compactMap({ $0 }) {
                let parsed = Self.parsePlaceInput(text)
                if prefecture == nil { prefecture = parsed.prefecture }
                let city = parsed.city
                    .split(separator: " ").last.map(String.init) ?? parsed.city
                if !city.isEmpty, !municipalities.contains(city) {
                    municipalities.append(city)
                }
            }
            if let shortName = place.shortName,
               !municipalities.contains(shortName) {
                municipalities.insert(shortName, at: 0)
            }
        }
        if prefecture == nil || municipalities.isEmpty {
            let location = CLLocation(latitude: coordinate.latitude,
                                      longitude: coordinate.longitude)
            // Reverse geocoding talks to Apple's service,
            // so it counts as communication too.
            let placemarks = try? await NetworkActivityCenter
                .shared.withActivity {
                    try await CLGeocoder()
                        .reverseGeocodeLocation(
                            location,
                            preferredLocale: Locale(
                                identifier: "ja_JP"))
                }
            if let placemark = placemarks?.first {
                if prefecture == nil {
                    prefecture = placemark.administrativeArea
                }
                for name in [placemark.locality, placemark.subLocality]
                .compactMap({ $0 }) where !municipalities.contains(name) {
                    municipalities.append(name)
                }
                if let locality = placemark.locality,
                   let subLocality = placemark.subLocality {
                    municipalities.insert(locality + subLocality, at: 0)
                }
            }
        }
        return (prefecture, municipalities)
    }

    /// Maps 市区町村 -> class20 -> class15 -> class10 (一次細分区域)
    /// -> office (府県予報区). Same-name municipalities are
    /// narrowed by prefecture; a city split into north/south
    /// regions (横浜市北部など) matches by prefix within the
    /// prefecture and takes the first region.
    private func jmaRegion(place: WeatherPlace,
                           coordinate: CLLocationCoordinate2D)
        async -> (office: String, class10: String)? {
        guard let area = await jmaArea() else { return nil }
        let names = await placeNames(place: place, coordinate: coordinate)
        func ancestry(_ code20: String) -> (office: String, class10: String)? {
            guard let class15 = area.class20s[code20]?.parent,
                  let class10 = area.class15s[class15]?.parent,
                  let office = area.class10s[class10]?.parent
            else { return nil }
            return (office, class10)
        }
        func matchesPrefecture(_ office: String) -> Bool {
            guard let prefecture = names.prefecture else { return true }
            let core = prefecture
                .replacingOccurrences(of: "県", with: "")
                .replacingOccurrences(of: "府", with: "")
                .replacingOccurrences(of: "都", with: "")
            if area.offices[office]?.name.contains(core) == true {
                return true
            }
            if let center = area.offices[office]?.parent,
               area.centers[center]?.name.contains(core) == true {
                return true
            }
            // 北海道・沖縄など office名に県名が無い地域は
            // 市区町村名の一意性に任せる。
            return prefecture == "北海道" || prefecture == "沖縄県"
                || prefecture == "鹿児島県"
        }
        for municipality in names.municipalities {
            let exact = area.class20s.filter { $0.value.name == municipality }
            let candidates = exact.isEmpty
                ? area.class20s.filter { $0.value.name.hasPrefix(municipality) }
                : exact
            let narrowed = candidates.compactMap { code, _ -> (office: String, class10: String)? in
                guard let region = ancestry(code),
                      matchesPrefecture(region.office) else { return nil }
                return region
            }
            if let first = narrowed.sorted(by: { $0.class10 < $1.class10 }).first {
                return first
            }
        }
        // Prefecture alone: first class10 of its office.
        if let prefecture = names.prefecture,
           let office = area.offices.first(where: {
               $0.value.name == prefecture
                   || $0.value.name.hasPrefix(prefecture)
           })?.key,
           let class10 = area.class10s.first(where: {
               $0.value.parent == office
           })?.key {
            return (office, class10)
        }
        return nil
    }

    private func fetchJMAForecast(
        place: WeatherPlace,
        coordinate: CLLocationCoordinate2D,
        logicalDayKey: String,
        targetTimeBands: [WeatherTimeBand]
    ) async -> DailyForecast? {
        guard let region = await jmaRegion(place: place, coordinate: coordinate)
        else { return nil }
        // 十勝・奄美 have no own forecast file; their data is in
        // the neighbouring office file.
        let merged = ["014030": "014100", "460040": "460100"]
        let office = merged[region.office] ?? region.office
        guard let url = URL(string: "https://www.jma.go.jp/bosai/forecast/data/forecast/\(office).json")
        else { return nil }
        struct Report: Decodable {
            struct Series: Decodable {
                struct Area: Decodable {
                    struct Code: Decodable { var code: String }
                    var area: Code
                    var pops: [String]?
                    var temps: [String]?
                }
                var timeDefines: [String]
                var areas: [Area]
            }
            var reportDatetime: String
            var timeSeries: [Series]
        }
        var request = URLRequest(
            url: url,
            timeoutInterval: TimeInterval(TimeoutSettingsStore.parameters(for: currentUpdateMode).weatherSeconds))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await NetworkActivityCenter.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let reports = try? JSONDecoder().decode([Report].self, from: data),
              let report = reports.first else { return nil }
        // A stale report (updates stopped) is not used.
        let formatter = ISO8601DateFormatter()
        if let issued = formatter.date(from: report.reportDatetime),
           Date().timeIntervalSince(issued) > 14 * 3600 {
            return nil
        }
        // 6時間ごとの降水確率, kept per selected target
        // time band. Bands outside the selection never
        // count, and a selected band the report no longer
        // covers is absent rather than guessed.
        var probabilityByBand: [WeatherTimeBand: Int] = [:]
        for series in report.timeSeries {
            guard let area = series.areas.first(where: {
                $0.area.code == region.class10
            }), let pops = area.pops else { continue }
            for (index, time) in series.timeDefines.enumerated()
            where time.hasPrefix(logicalDayKey) {
                // "2027-01-01T06:00:00+09:00": the band
                // starts at the hour in the timestamp.
                let hourText = time.dropFirst(
                    logicalDayKey.count + 1).prefix(2)
                guard let hour = Int(hourText),
                      let band = WeatherTimeBand.band(
                        forHour: hour),
                      targetTimeBands.contains(band),
                      pops.indices.contains(index),
                      let value = Int(pops[index])
                else { continue }
                probabilityByBand[band] = max(
                    probabilityByBand[band] ?? value, value)
            }
        }
        let bandProbabilities = targetTimeBands.compactMap {
            band in
            probabilityByBand[band].map {
                (band: band, probability: $0)
            }
        }
        guard !bandProbabilities.isEmpty else { return nil }
        // Temperatures in the JMA file are per observation
        // point, not per region, so they are not shown rather
        // than risking another place's values.
        return DailyForecast(
            bandProbabilities: bandProbabilities,
            lowTemperature: nil,
            highTemperature: nil,
            sourceName: "気象庁")
    }

    private func fetchOpenMeteoForecast(
        coordinate: CLLocationCoordinate2D,
        logicalDayKey: String,
        targetTimeBands: [WeatherTimeBand]
    ) async -> DailyForecast? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(coordinate.longitude)),
            // Hourly probabilities, reduced to the same
            // selected six-hour bands as the JMA forecast,
            // so the fallback never decides on a band the
            // user excluded. The daily maximum is not used.
            URLQueryItem(name: "hourly", value: "precipitation_probability"),
            URLQueryItem(name: "daily", value: "temperature_2m_min,temperature_2m_max"),
            URLQueryItem(name: "timezone", value: "auto"),
            // Yesterday is included so a logical day that started
            // before midnight (day-boundary setting) still matches.
            URLQueryItem(name: "past_days", value: "1"),
            URLQueryItem(name: "forecast_days", value: "2"),
        ]
        guard let url = components.url else { return nil }
        struct Response: Decodable {
            struct Hourly: Decodable {
                var time: [String]
                var precipitationProbability: [Double?]?

                enum CodingKeys: String, CodingKey {
                    case time
                    case precipitationProbability =
                        "precipitation_probability"
                }
            }
            struct Daily: Decodable {
                var time: [String]
                var temperature2mMin: [Double?]?
                var temperature2mMax: [Double?]?

                enum CodingKeys: String, CodingKey {
                    case time
                    case temperature2mMin = "temperature_2m_min"
                    case temperature2mMax = "temperature_2m_max"
                }
            }
            var hourly: Hourly?
            var daily: Daily?
        }
        do {
            var request = URLRequest(url: url, timeoutInterval: TimeInterval(TimeoutSettingsStore.parameters(for: currentUpdateMode).weatherSeconds))
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await NetworkActivityCenter.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let decoded = try? JSONDecoder().decode(Response.self, from: data),
                  let hourly = decoded.hourly,
                  let probabilities = hourly.precipitationProbability
            else { return nil }
            var probabilityByBand: [WeatherTimeBand: Int] = [:]
            for (index, time) in hourly.time.enumerated()
            where time.hasPrefix(logicalDayKey) {
                // "2027-01-01T06:00" in the place's own
                // timezone (timezone=auto).
                let hourText = time.dropFirst(
                    logicalDayKey.count + 1).prefix(2)
                guard let hour = Int(hourText),
                      let band = WeatherTimeBand.band(
                        forHour: hour),
                      targetTimeBands.contains(band),
                      probabilities.indices.contains(index),
                      let value = probabilities[index]
                else { continue }
                let probability = Int(value.rounded())
                probabilityByBand[band] = max(
                    probabilityByBand[band] ?? probability,
                    probability)
            }
            let bandProbabilities = targetTimeBands.compactMap {
                band in
                probabilityByBand[band].map {
                    (band: band, probability: $0)
                }
            }
            guard !bandProbabilities.isEmpty else { return nil }
            func dailyValue(_ array: [Double?]?) -> Double? {
                guard let daily = decoded.daily,
                      let index = daily.time.firstIndex(
                        of: logicalDayKey),
                      let array,
                      array.indices.contains(index)
                else { return nil }
                return array[index]
            }
            return DailyForecast(
                bandProbabilities: bandProbabilities,
                lowTemperature: dailyValue(
                    decoded.daily?.temperature2mMin),
                highTemperature: dailyValue(
                    decoded.daily?.temperature2mMax))
        } catch {
            return nil
        }
    }
}

// MARK: - Settings section

struct WeatherTaskSettingsSection: View {
    @ObservedObject var store: WeatherTaskStore
    /// Task tags in category order, for the created task's tag.
    var taskTags: [String] = []
    @Binding var isExpanded: Bool
    var onToggle: (Bool) -> Void
    var onRecheckNeeded: () -> Void
    var onCheckNow: () -> Void
    var onPermission: () -> Void

    @State private var cityText = ""
    @State private var newTagText = ""

    var body: some View {
        DisclosureGroup("天気", isExpanded: $isExpanded) {
            Toggle("天気でタスクを作成する", isOn: Binding(
                get: { store.enabled },
                set: { onToggle($0) }
            ))
            if store.enabled {
                Text("対象時刻範囲")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                // Two bands per row. The last selected band
                // cannot be deselected; stopping altogether
                // is the toggle above.
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8),
                    ],
                    spacing: 8
                ) {
                    ForEach(WeatherTimeBand.allCases) { band in
                        let selected = store.targetTimeBands
                            .contains(band)
                        Button {
                            if store.setTargetTimeBand(
                                band, selected: !selected) {
                                onRecheckNeeded()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: selected
                                    ? "checkmark.square.fill"
                                    : "square")
                                Text(band.label)
                                    .lineLimit(2)
                                    .multilineTextAlignment(
                                        .leading)
                                Spacer(minLength: 0)
                            }
                            .frame(
                                maxWidth: .infinity,
                                minHeight: 44,
                                alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .disabled(selected
                            && store.targetTimeBands.count == 1)
                        .accessibilityLabel(
                            "対象時刻範囲 \(band.label)")
                        .accessibilityValue(
                            selected ? "選択中" : "未選択")
                    }
                }
                Picker("降水確率", selection: Binding(
                    get: { store.rainProbabilityThreshold },
                    set: { threshold in
                        if store.setRainProbabilityThreshold(
                            threshold) {
                            onRecheckNeeded()
                        }
                    }
                )) {
                    ForEach(
                        WeatherTaskState
                            .rainProbabilityThresholdChoices,
                        id: \.self
                    ) { threshold in
                        Text("\(threshold)%以上で作成")
                            .tag(threshold)
                    }
                }
                .tint(.primary)
                .accessibilityLabel("降水確率の条件")
                .accessibilityValue(
                    "\(store.rainProbabilityThreshold)%以上で作成")
            }
            if store.places.isEmpty {
                Text("場所を登録してください")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("登録した場所（上が優先）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(Array(store.places.enumerated()), id: \.element.id) { index, place in
                    HStack {
                        if place.isCurrentLocation {
                            Image(systemName: "location.fill")
                                .foregroundStyle(.secondary)
                        }
                        Text(place.displayName)
                        Spacer()
                        Button {
                            store.movePlace(id: place.id, offset: -1)
                            onRecheckNeeded()
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)
                        .accessibilityLabel("\(place.displayName)を上へ")
                        Button {
                            store.movePlace(id: place.id, offset: 1)
                            onRecheckNeeded()
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == store.places.count - 1)
                        .accessibilityLabel("\(place.displayName)を下へ")
                        Button(role: .destructive) {
                            store.removePlace(id: place.id)
                            onRecheckNeeded()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(place.displayName)を削除")
                    }
                }
            }
            if !store.includesCurrentLocation {
                Button {
                    store.addCurrentLocation()
                    onRecheckNeeded()
                } label: {
                    HStack {
                        Image(systemName: "location.fill")
                        Text("現在地を追加")
                        Spacer()
                        Image(systemName: "plus.circle")
                    }
                }
            }
            HStack {
                TextField("市区町村名（例：埼玉県富士見市）", text: $cityText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { search() }
                Button("検索") { search() }
                    .disabled(cityText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || store.isSearchingPlaces)
            }
            if store.isSearchingPlaces {
                Text("探しています…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !store.candidates.isEmpty {
                Text("候補から選んでください")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(store.candidates) { candidate in
                    Button {
                        store.selectCandidate(candidate)
                        cityText = ""
                        onRecheckNeeded()
                    } label: {
                        HStack {
                            Text(candidate.displayName)
                            Spacer()
                            Image(systemName: "plus.circle")
                        }
                    }
                }
            }
            Toggle("作成するタスクの開始時刻を設定", isOn: Binding(
                get: { store.startTimeEnabled },
                set: { store.setStartTime(enabled: $0,
                                          hour: store.startHour,
                                          minute: store.startMinute) }
            ))
            if store.startTimeEnabled {
                DatePicker("作成するタスクの開始時刻", selection: Binding(
                    get: {
                        Calendar.current.date(
                            bySettingHour: store.startHour,
                            minute: store.startMinute,
                            second: 0, of: Date()) ?? Date()
                    },
                    set: { date in
                        let calendar = Calendar.current
                        store.setStartTime(
                            enabled: true,
                            hour: calendar.component(.hour, from: date),
                            minute: calendar.component(.minute, from: date))
                    }
                ), displayedComponents: .hourAndMinute)
            }
            Text("タグ")
                .font(.caption)
                .foregroundStyle(.secondary)
            // The same two-row chip selection as the
            // task editors; all off means タグなし.
            // New tags are made in the task editor, so
            // no new-tag field here.
            TagChipSelectionView(
                options: taskTags,
                selected: Binding(
                    get: { Set(store.taskTags) },
                    set: { selected in
                        store.setTaskTags(
                            TaskTags.ordered(
                                Array(selected),
                                by: taskTags))
                    }),
                newTag: $newTagText,
                showsNewTagField: false)
            if store.enabled {
                if store.locationPermissionNeeded {
                    Button("現在地の許可を確認") { onPermission() }
                }
                Button("今日の予報を今すぐ確認") { onCheckNow() }
                    .disabled(store.isChecking)
                if let status = store.statusText {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            SettingsExplanationView("傘タスク：予報を確認し、条件でその日だけ出します。朝にアプリを開いたときと、日替わり処理（裏）のときに、その日の予報を確認します。対象時刻範囲で選んだ時間帯の降水確率が\(store.rainProbabilityThreshold)%以上で「傘を持っていく」をその日だけ出し、選んだ時間帯の中で一番高い降水確率がタスク名に入ります。期限はその日の終わりで、過ぎたら自動で終了します。場所は複数登録でき、現在地も同じリストに入れられます。条件に当たった場所のうち一番上の場所がタスク名に入ります。現在地は確認のときだけ使い、取得できないときはその場所だけ飛ばします。天気予報：気象庁（取得できないときのみOpen-Meteo）")
        }
        .onAppear {
            // Convert the old 「一番上のタスクタグ」
            // choice once, with the tag order as it is
            // when the settings are first shown.
            store.convertLegacyTaskTagIfNeeded(
                taskTagsInOrder: taskTags)
        }
    }

    private func search() {
        let text = cityText
        Task { await store.searchPlaces(text) }
    }
}
