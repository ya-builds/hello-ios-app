import SwiftUI
import CoreLocation

// MARK: - Weather tasks (umbrella)

enum WeatherTaskKind: String, Codable, CaseIterable, Equatable {
    case umbrella

    var title: String { "傘を持っていく" }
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
    /// Task tag for the created task. Nil means the first task tag.
    var taskTag: String?

    init() {
        // The default list is the current location alone, matching
        // the old default source.
        places = [.currentLocation]
        locationListUnified = true
    }

    init(from decoder: Decoder) throws {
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
        startHour = min(max(try container.decodeIfPresent(Int.self, forKey: .startHour) ?? 7, 0), 23)
        startMinute = min(max(try container.decodeIfPresent(Int.self, forKey: .startMinute) ?? 0, 0), 59)
        taskTag = try container.decodeIfPresent(String.self, forKey: .taskTag)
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

    private let locationFetcher = OneShotLocationFetcher()
    private let stateKey = "pocketLink.weatherTasks.v1"

    /// Rain probability (%) at or above which an umbrella task is made.
    static let rainProbabilityThreshold = 50

    init() {
        if let data = UserDefaults.standard.data(forKey: stateKey),
           let decoded = try? JSONDecoder().decode(WeatherTaskState.self, from: data) {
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
    var taskTag: String? { state.taskTag }

    func setStartTime(enabled: Bool, hour: Int, minute: Int) {
        state.startTimeEnabled = enabled
        state.startHour = min(max(hour, 0), 23)
        state.startMinute = min(max(minute, 0), 59)
        save()
    }

    /// Nil (or empty) means the first task tag.
    func setTaskTag(_ tag: String?) {
        let trimmed = tag?.trimmingCharacters(in: .whitespacesAndNewlines)
        state.taskTag = (trimmed?.isEmpty ?? true) ? nil : trimmed
        save()
    }

    private static func normalised(_ input: WeatherTaskState) -> WeatherTaskState {
        var state = input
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
        // Keep roughly the last three months of creation records.
        let cutoff = dayKey(Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date())
        state.createdRecordKeys = Array(Set(state.createdRecordKeys))
            .filter { $0 >= cutoff }
            .sorted()
        return state
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: stateKey)
        }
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

    /// A missing state (older backup) means the feature is off.
    /// Creation records already on this device are always kept, so
    /// restoring a backup can never create the same day's task twice.
    /// An imported "on" state never asks for location permission by
    /// itself; the settings button does that.
    func importState(_ imported: WeatherTaskState?) {
        let keptRecords = Set(state.createdRecordKeys)
        var next = Self.normalised(imported ?? WeatherTaskState())
        next.createdRecordKeys = Array(keptRecords.union(next.createdRecordKeys)).sorted()
        // Let the next morning check run for the imported settings.
        next.lastCheckedDayKey = nil
        state = next
        statusText = state.lastSummary
        refreshPermissionFlag()
        save()
    }

    func resetSettings() {
        var next = WeatherTaskState()
        next.createdRecordKeys = state.createdRecordKeys
        state = next
        statusText = nil
        refreshPermissionFlag()
        save()
    }

    // MARK: Settings changes

    func setEnabled(_ on: Bool) {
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
        state.lastCheckedDayKey = nil
        statusText = nil
        save()
    }

    func removePlace(id: UUID) {
        state.places.removeAll { $0.id == id }
        state = Self.normalised(state)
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
        state.lastCheckedDayKey = nil
        save()
    }

    // MARK: Checking

    private struct DailyForecast {
        var rainProbability: Int?
        var lowTemperature: Double?
        var highTemperature: Double?

        var kinds: [WeatherTaskKind] {
            var result: [WeatherTaskKind] = []
            if let rainProbability, rainProbability >= WeatherTaskStore.rainProbabilityThreshold {
                result.append(.umbrella)
            }
            return result
        }

        var memoText: String {
            var parts: [String] = []
            if let rainProbability { parts.append("降水確率\(rainProbability)%") }
            if let lowTemperature, let highTemperature {
                parts.append("最低\(Int(lowTemperature.rounded()))℃／最高\(Int(highTemperature.rounded()))℃")
            }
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
    func check(boundary: DayBoundary, force: Bool = false,
               askLocationPermission: Bool = false,
               fromBackgroundShortcut: Bool = false,
               createTask: (WeatherTaskKind, Date, String, String) -> Bool) async -> [String] {
        guard state.enabled, !isChecking else { return [] }
        currentUpdateMode = fromBackgroundShortcut ? .batch : .screen
        let today = boundary.logicalDate(for: Date())
        let todayKey = Self.dayKey(today)
        if !force {
            guard state.lastCheckedDayKey != todayKey else { return [] }
            // Morning only when the app is opened: an umbrella task
            // first appearing in the evening would not help anyone.
            // The day-rollover Shortcut runs at the user's chosen
            // time (just after the day boundary), so it checks
            // whenever it runs. Either way it is once per day, and
            // a failed location/forecast fetch does not mark the
            // day checked.
            guard fromBackgroundShortcut
                    || Calendar.current.component(.hour, from: Date()) < 12
            else { return [] }
        }
        isChecking = true
        defer { isChecking = false }

        // Forecasts in priority order (top place first). The
        // current location is one entry in the same list; when it
        // cannot be fetched (no permission, no fix) only that entry
        // is skipped and the next place is checked. The location is
        // fetched once, at check time only.
        var checked: [(placeName: String, titleName: String?, forecast: DailyForecast)] = []
        var anyFailure = false
        guard !state.places.isEmpty else {
            statusText = "場所を登録してください"
            return []
        }
        statusText = nil
        for place in state.places {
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
                  let forecast = await fetchForecast(coordinate: coordinate,
                                                     logicalDayKey: todayKey) else {
                anyFailure = true
                continue
            }
            checked.append((resolvedPlace.displayName,
                            resolvedPlace.isCurrentLocation ? nil : resolvedPlace.titleName,
                            forecast))
        }
        if checked.isEmpty {
            // Nothing could be checked: do not mark the day done,
            // so the next open retries.
            if statusText == nil { statusText = "天気予報を取得できませんでした" }
            refreshPermissionFlag()
            return []
        }

        var messages: [String] = []
        var records = Set(state.createdRecordKeys)
        for kind in WeatherTaskKind.allCases {
            // The topmost place whose forecast matches names the task.
            let matching = checked.filter { $0.forecast.kinds.contains(kind) }
            guard let first = matching.first else { continue }
            let recordKey = "\(todayKey)|\(kind.rawValue)"
            guard !records.contains(recordKey) else { continue }
            let title = first.titleName.map { "\(kind.title)（\($0)）" } ?? kind.title
            let memo = matching.map { entry in
                entry.forecast.memoText.isEmpty
                    ? entry.placeName
                    : "\(entry.placeName)：\(entry.forecast.memoText)"
            }.joined(separator: "\n")
            if createTask(kind, today, memo, title) {
                records.insert(recordKey)
                messages.append("天気タスクを追加しました：\(title)")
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
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let decoded = try? JSONDecoder().decode(Response.self, from: data) else { return [] }
            return decoded.results ?? []
        } catch {
            return []
        }
    }

    private func fetchForecast(coordinate: CLLocationCoordinate2D,
                               logicalDayKey: String) async -> DailyForecast? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(coordinate.longitude)),
            URLQueryItem(name: "daily", value: "precipitation_probability_max,temperature_2m_min,temperature_2m_max"),
            URLQueryItem(name: "timezone", value: "auto"),
            // Yesterday is included so a logical day that started
            // before midnight (day-boundary setting) still matches.
            URLQueryItem(name: "past_days", value: "1"),
            URLQueryItem(name: "forecast_days", value: "2"),
        ]
        guard let url = components.url else { return nil }
        struct Response: Decodable {
            struct Daily: Decodable {
                var time: [String]
                var precipitationProbabilityMax: [Double?]?
                var temperature2mMin: [Double?]?
                var temperature2mMax: [Double?]?

                enum CodingKeys: String, CodingKey {
                    case time
                    case precipitationProbabilityMax = "precipitation_probability_max"
                    case temperature2mMin = "temperature_2m_min"
                    case temperature2mMax = "temperature_2m_max"
                }
            }
            var daily: Daily?
        }
        do {
            var request = URLRequest(url: url, timeoutInterval: TimeInterval(TimeoutSettingsStore.parameters(for: currentUpdateMode).weatherSeconds))
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let decoded = try? JSONDecoder().decode(Response.self, from: data),
                  let daily = decoded.daily,
                  let index = daily.time.firstIndex(of: logicalDayKey) else { return nil }
            func value(_ array: [Double?]?) -> Double? {
                guard let array, array.indices.contains(index) else { return nil }
                return array[index]
            }
            return DailyForecast(
                rainProbability: value(daily.precipitationProbabilityMax).map { Int($0.rounded()) },
                lowTemperature: value(daily.temperature2mMin),
                highTemperature: value(daily.temperature2mMax))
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
    var onPlacesChange: () -> Void
    var onCheckNow: () -> Void
    var onPermission: () -> Void

    @State private var cityText = ""

    var body: some View {
        DisclosureGroup("天気タスク", isExpanded: $isExpanded) {
            Toggle("天気でタスクを出す", isOn: Binding(
                get: { store.enabled },
                set: { onToggle($0) }
            ))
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
                            onPlacesChange()
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .disabled(index == 0)
                        .accessibilityLabel("\(place.displayName)を上へ")
                        Button {
                            store.movePlace(id: place.id, offset: 1)
                            onPlacesChange()
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .disabled(index == store.places.count - 1)
                        .accessibilityLabel("\(place.displayName)を下へ")
                        Button(role: .destructive) {
                            store.removePlace(id: place.id)
                            onPlacesChange()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("\(place.displayName)を削除")
                    }
                    .buttonStyle(.borderless)
                }
            }
            if !store.includesCurrentLocation {
                Button {
                    store.addCurrentLocation()
                    onPlacesChange()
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
                        onPlacesChange()
                    } label: {
                        HStack {
                            Text(candidate.displayName)
                            Spacer()
                            Image(systemName: "plus.circle")
                        }
                    }
                }
            }
            Toggle("開始時刻を設定", isOn: Binding(
                get: { store.startTimeEnabled },
                set: { store.setStartTime(enabled: $0,
                                          hour: store.startHour,
                                          minute: store.startMinute) }
            ))
            if store.startTimeEnabled {
                DatePicker("開始時刻", selection: Binding(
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
            Picker("タグ", selection: Binding(
                get: { store.taskTag ?? "" },
                set: { store.setTaskTag($0.isEmpty ? nil : $0) }
            )) {
                Text("一番上のタスクタグ").tag("")
                ForEach(taskTags, id: \.self) { tag in
                    Text(tag).tag(tag)
                }
                if let selected = store.taskTag, !taskTags.contains(selected) {
                    Text(selected).tag(selected)
                }
            }
            .tint(.primary)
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
            Text("朝にアプリを開いたときと、日替わり処理（裏）のときに、その日の予報を確認します。降水確率\(WeatherTaskStore.rainProbabilityThreshold)%以上で「傘を持っていく」をその日だけ出します。期限はその日の終わりで、過ぎたら自動で終了します。場所は複数登録でき、現在地も同じリストに入れられます。条件に当たった場所のうち一番上の場所がタスク名に入ります。現在地は確認のときだけ使い、取得できないときはその場所だけ飛ばします。天気予報：Open-Meteo")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func search() {
        let text = cityText
        Task { await store.searchPlaces(text) }
    }
}
