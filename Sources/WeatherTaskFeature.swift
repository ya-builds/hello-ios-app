import SwiftUI
import CoreLocation

// MARK: - Weather tasks (umbrella / coat)

enum WeatherTaskKind: String, Codable, CaseIterable, Equatable {
    case umbrella
    case coat

    var title: String {
        switch self {
        case .umbrella: return "傘を持っていく"
        case .coat: return "上着を持っていく"
        }
    }
}

enum WeatherLocationSource: String, Codable, CaseIterable, Identifiable, Equatable {
    case current
    case city

    var id: String { rawValue }
    var label: String { self == .current ? "現在地" : "市区町村" }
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
    /// "2026-12-24|umbrella" keys for days a weather task was
    /// already created (or already existed). A recorded day is
    /// never created again, even after the task is completed,
    /// skipped or deleted.
    var createdRecordKeys: [String] = []
    /// Logical day key of the last successful forecast check.
    var lastCheckedDayKey: String?
    var lastSummary: String?

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        source = try container.decodeIfPresent(WeatherLocationSource.self, forKey: .source) ?? .current
        cityName = try container.decodeIfPresent(String.self, forKey: .cityName) ?? ""
        cityLatitude = try container.decodeIfPresent(Double.self, forKey: .cityLatitude)
        cityLongitude = try container.decodeIfPresent(Double.self, forKey: .cityLongitude)
        resolvedCityName = try container.decodeIfPresent(String.self, forKey: .resolvedCityName)
        createdRecordKeys = try container.decodeIfPresent([String].self, forKey: .createdRecordKeys) ?? []
        lastCheckedDayKey = try container.decodeIfPresent(String.self, forKey: .lastCheckedDayKey)
        lastSummary = try container.decodeIfPresent(String.self, forKey: .lastSummary)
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
    @Published private(set) var locationPermissionNeeded = false

    private let locationFetcher = OneShotLocationFetcher()
    private let stateKey = "pocketLink.weatherTasks.v1"

    /// Rain probability (%) at or above which an umbrella task is made.
    static let rainProbabilityThreshold = 50
    /// A coat task is made when the low is at or below this, or the
    /// high is at or below `coatHighThreshold`.
    static let coatLowThreshold = 10.0
    static let coatHighThreshold = 15.0

    init() {
        if let data = UserDefaults.standard.data(forKey: stateKey),
           let decoded = try? JSONDecoder().decode(WeatherTaskState.self, from: data) {
            state = Self.normalised(decoded)
        }
        statusText = state.lastSummary
        refreshPermissionFlag()
    }

    var enabled: Bool { state.enabled }
    var source: WeatherLocationSource { state.source }
    var cityName: String { state.cityName }

    private static func normalised(_ input: WeatherTaskState) -> WeatherTaskState {
        var state = input
        state.cityName = state.cityName.trimmingCharacters(in: .whitespacesAndNewlines)
        if state.cityLatitude == nil || state.cityLongitude == nil {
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
            && state.source == .current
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

    func setSource(_ source: WeatherLocationSource) {
        guard source != state.source else { return }
        state.source = source
        state.lastCheckedDayKey = nil
        refreshPermissionFlag()
        save()
    }

    func setCityName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != state.cityName else { return }
        state.cityName = trimmed
        state.cityLatitude = nil
        state.cityLongitude = nil
        state.resolvedCityName = nil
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
            let coldLow = lowTemperature.map { $0 <= WeatherTaskStore.coatLowThreshold } ?? false
            let coldHigh = highTemperature.map { $0 <= WeatherTaskStore.coatHighThreshold } ?? false
            if coldLow || coldHigh {
                result.append(.coat)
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
               createTask: (WeatherTaskKind, Date, String) -> Bool) async -> [String] {
        guard state.enabled, !isChecking else { return [] }
        let today = boundary.logicalDate(for: Date())
        let todayKey = Self.dayKey(today)
        if !force {
            guard state.lastCheckedDayKey != todayKey else { return [] }
            // Morning only: an umbrella task first appearing in the
            // evening would not help anyone.
            guard Calendar.current.component(.hour, from: Date()) < 12 else { return [] }
        }
        isChecking = true
        defer { isChecking = false }

        guard let coordinate = await resolveCoordinate(askPermission: askLocationPermission) else {
            refreshPermissionFlag()
            return []
        }
        guard let forecast = await fetchForecast(coordinate: coordinate, logicalDayKey: todayKey) else {
            statusText = "天気予報を取得できませんでした"
            return []
        }

        var messages: [String] = []
        var records = Set(state.createdRecordKeys)
        for kind in forecast.kinds {
            let recordKey = "\(todayKey)|\(kind.rawValue)"
            guard !records.contains(recordKey) else { continue }
            if createTask(kind, today, forecast.memoText) {
                records.insert(recordKey)
                messages.append("天気タスクを追加しました：\(kind.title)")
            }
        }
        state.createdRecordKeys = Array(records).sorted()
        state.lastCheckedDayKey = todayKey
        let place = state.source == .city
            ? (state.resolvedCityName ?? state.cityName)
            : "現在地"
        let summary = forecast.memoText.isEmpty
            ? "\(place)の今日の予報を確認しました"
            : "\(place)：\(forecast.memoText)"
        state.lastSummary = summary
        statusText = summary
        refreshPermissionFlag()
        save()
        return messages
    }

    private func resolveCoordinate(askPermission: Bool) async -> CLLocationCoordinate2D? {
        switch state.source {
        case .current:
            let coordinate = await locationFetcher.fetch(askPermission: askPermission)
            if coordinate == nil {
                statusText = locationFetcher.authorizationStatus == .denied
                    || locationFetcher.authorizationStatus == .restricted
                    ? "現在地の許可がありません。市区町村に切り替えるか、設定アプリで許可してください"
                    : "現在地を取得できませんでした"
            }
            return coordinate
        case .city:
            if let latitude = state.cityLatitude, let longitude = state.cityLongitude {
                return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            }
            guard !state.cityName.isEmpty else {
                statusText = "市区町村名を登録してください"
                return nil
            }
            guard let resolved = await geocode(cityName: state.cityName) else {
                statusText = "「\(state.cityName)」の場所が見つかりませんでした"
                return nil
            }
            state.cityLatitude = resolved.coordinate.latitude
            state.cityLongitude = resolved.coordinate.longitude
            state.resolvedCityName = resolved.name
            save()
            return resolved.coordinate
        }
    }

    private func geocode(cityName: String) async -> (name: String, coordinate: CLLocationCoordinate2D)? {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [
            URLQueryItem(name: "name", value: cityName),
            URLQueryItem(name: "count", value: "5"),
            URLQueryItem(name: "language", value: "ja"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = components.url else { return nil }
        struct Response: Decodable {
            struct Result: Decodable {
                var name: String
                var latitude: Double
                var longitude: Double
                var countryCode: String?
                var admin1: String?

                enum CodingKeys: String, CodingKey {
                    case name, latitude, longitude, admin1
                    case countryCode = "country_code"
                }
            }
            var results: [Result]?
        }
        do {
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let decoded = try? JSONDecoder().decode(Response.self, from: data),
                  let results = decoded.results, !results.isEmpty else { return nil }
            let chosen = results.first { $0.countryCode == "JP" } ?? results[0]
            let displayName = [chosen.admin1, chosen.name]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            return (displayName.isEmpty ? chosen.name : displayName,
                    CLLocationCoordinate2D(latitude: chosen.latitude, longitude: chosen.longitude))
        } catch {
            return nil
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
            var request = URLRequest(url: url, timeoutInterval: 15)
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
    @Binding var isExpanded: Bool
    var onToggle: (Bool) -> Void
    var onSourceChange: (WeatherLocationSource) -> Void
    var onCitySave: (String) -> Void
    var onCheckNow: () -> Void
    var onPermission: () -> Void

    @State private var cityText = ""

    var body: some View {
        DisclosureGroup("天気タスク", isExpanded: $isExpanded) {
            Toggle("天気でタスクを出す", isOn: Binding(
                get: { store.enabled },
                set: { onToggle($0) }
            ))
            Picker("場所", selection: Binding(
                get: { store.source },
                set: { onSourceChange($0) }
            )) {
                ForEach(WeatherLocationSource.allCases) { source in
                    Text(source.label).tag(source)
                }
            }
            .tint(.primary)
            if store.source == .city {
                HStack {
                    TextField("市区町村名（例：富士見市）", text: $cityText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { onCitySave(cityText) }
                    Button("確認") { onCitySave(cityText) }
                        .disabled(cityText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if store.enabled {
                if store.locationPermissionNeeded {
                    Button("現在地の許可を確認") { onPermission() }
                } else {
                    Button("今日の予報を今すぐ確認") { onCheckNow() }
                        .disabled(store.isChecking)
                }
                if let status = store.statusText {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text("朝にアプリを開いたとき、その日の予報を確認します。降水確率\(WeatherTaskStore.rainProbabilityThreshold)%以上で「傘を持っていく」、最低\(Int(WeatherTaskStore.coatLowThreshold))℃以下か最高\(Int(WeatherTaskStore.coatHighThreshold))℃以下で「上着を持っていく」をその日だけ出します。現在地は確認のときだけ使います。天気予報：Open-Meteo")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .task(id: isExpanded) {
            if isExpanded && cityText.isEmpty {
                cityText = store.cityName
            }
        }
    }
}
