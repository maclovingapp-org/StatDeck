import Foundation
import Synchronization
import Testing
@testable import StatDeckCore

// MARK: - Test doubles

/// Canned HTTP responses keyed by "host/path". Never touches the network.
struct FakeHTTPClient: HTTPClient {
    struct Canned: Sendable {
        var status: Int
        var headers: [String: String] = [:]
        var body: Data
    }

    final class Storage: Sendable {
        let responses = Mutex<[String: Canned]>([:])
        let requests = Mutex<[URLRequest]>([])
    }

    let storage = Storage()

    func set(_ key: String, _ canned: Canned) { storage.responses.withLock { $0[key] = canned } }
    func set(_ key: String, status: Int = 200, headers: [String: String] = [:], fixture: String) throws {
        set(key, Canned(status: status, headers: headers, body: try loadFixture(fixture)))
    }
    func set(_ key: String, status: Int, headers: [String: String] = [:], json: String) {
        set(key, Canned(status: status, headers: headers, body: Data(json.utf8)))
    }

    var requests: [URLRequest] { storage.requests.withLock { $0 } }
    func requestCount(_ key: String) -> Int { requests.filter { Self.key(for: $0.url!) == key }.count }

    static func key(for url: URL) -> String { (url.host() ?? "") + url.path() }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        storage.requests.withLock { $0.append(request) }
        let url = request.url!
        guard let canned = storage.responses.withLock({ $0[Self.key(for: url)] }) else {
            throw WeatherError.network("No canned response for \(Self.key(for: url))")
        }
        let response = HTTPURLResponse(url: url, statusCode: canned.status, httpVersion: "HTTP/1.1",
                                       headerFields: canned.headers)!
        return (canned.body, response)
    }
}

func loadFixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private let forecastKey = "api.open-meteo.com/v1/forecast"
private let geocodingKey = "geocoding-api.open-meteo.com/v1/search"
private let alertsKey = "api.weather.gov/alerts/active"

/// `current.time` of the captured Berlin fixture (2026-09-27 04:15 UTC).
private let berlinNow = Date(timeIntervalSince1970: 1_790_482_500)

private let berlin = SavedLocation(name: "Berlin", region: "State of Berlin, Germany", countryCode: "DE",
                                   latitude: 52.52, longitude: 13.41, timeZoneIdentifier: "Europe/Berlin")
private let kansas = SavedLocation(name: "Manhattan", region: "Kansas, United States", countryCode: "US",
                                   latitude: 39.1836, longitude: -96.5717, timeZoneIdentifier: "America/Chicago")

private func makeTempDirectory() -> URL {
    FileManager.default.temporaryDirectory
        .appending(path: "StatDeckWeatherTests-\(UUID().uuidString)", directoryHint: .isDirectory)
}

private func queryItems(_ url: URL) -> [String: String] {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
}

// MARK: - Open-Meteo forecast

@Suite struct WeatherOpenMeteoTests {
    @Test func decodesCapturedBerlinForecast() async throws {
        let http = FakeHTTPClient()
        try http.set(forecastKey, fixture: "weather-openmeteo-berlin")
        let provider = OpenMeteoProvider(client: http)

        let report = try await provider.fetchReport(for: berlin, now: berlinNow)

        #expect(report.locationID == berlin.id)
        #expect(report.fetchedAt == berlinNow)
        #expect(report.attribution == "Weather data by Open-Meteo.com (CC BY 4.0)")
        #expect(report.attributionURL == URL(string: "https://open-meteo.com/"))

        let c = report.current
        #expect(c.time == berlinNow)
        #expect(c.temperature == 12.5)
        #expect(c.apparentTemperature == 10.7)
        #expect(c.humidity == 76)
        #expect(c.condition == .partlyCloudy)   // WMO 2
        #expect(c.isDay == false)
        #expect(c.pressure == 1025.3)
        #expect(c.windSpeed == 9.5)
        #expect(c.windGust == 22.3)
        #expect(c.windDirection == 99)
        #expect(c.dewPoint == 8.4)
        #expect(c.visibility == 22840)
        #expect(c.uvIndex == 0)

        // 336 hourly values trimmed to the current hour + next 47.
        #expect(report.hourly.count == 48)
        let first = try #require(report.hourly.first)
        let last = try #require(report.hourly.last)
        #expect(first.time <= berlinNow && berlinNow < first.time.addingTimeInterval(3600))
        #expect(last.time.timeIntervalSince(first.time) == 47 * 3600)

        #expect(report.daily.count == 14)
        let today = try #require(report.daily.first)
        #expect(today.high == 23.5)
        #expect(today.low == 12.4)
        #expect(today.sunrise == Date(timeIntervalSince1970: 1_790_485_228))
        #expect(today.sunset == Date(timeIntervalSince1970: 1_790_527_991))
        #expect(today.windDirectionDominant == 114)
        #expect(report.alerts.isEmpty)

        let request = try #require(http.requests.first)
        let q = queryItems(try #require(request.url))
        #expect(q["timeformat"] == "unixtime")
        #expect(q["forecast_days"] == "14")
        #expect(q["timezone"] == "Europe/Berlin")
        #expect(q["temperature_unit"] == "celsius")
        #expect(q["wind_speed_unit"] == "kmh")
        #expect(q["precipitation_unit"] == "mm")
        #expect(q["current"]?.contains("uv_index") == true)
        #expect(q["hourly"]?.contains("precipitation_probability") == true)
        #expect(q["daily"]?.contains("wind_direction_10m_dominant") == true)
    }

    @Test func unknownZoneFallsBackToAuto() {
        var somewhere = berlin
        somewhere.timeZoneIdentifier = "Not/AZone"
        let url = OpenMeteoProvider(client: FakeHTTPClient()).requestURL(for: somewhere)
        #expect(queryItems(url)["timezone"] == "auto")
    }

    @Test func toleratesMissingAndMalformedOptionalFields() async throws {
        let http = FakeHTTPClient()
        // No daily block, sparse current, a null temperature, and a malformed uv_index array.
        http.set(forecastKey, status: 200, json: """
        {"current": {"time": 1790482500, "temperature_2m": 4.5},
         "hourly": {"time": [1790478000, 1790481600, 1790485200, 1790488800],
                    "temperature_2m": [3.0, 4.0, null, 6.0],
                    "uv_index": "not-an-array"}}
        """)
        let report = try await OpenMeteoProvider(client: http).fetchReport(for: berlin, now: berlinNow)

        #expect(report.current.temperature == 4.5)
        #expect(report.current.humidity == nil)
        #expect(report.current.windSpeed == nil)
        #expect(report.current.condition == .unknown)
        #expect(report.daily.isEmpty)
        // Hour 1790478000 is past, the null-temperature hour is skipped.
        #expect(report.hourly.map(\.temperature) == [4.0, 6.0])
        #expect(report.hourly.allSatisfy { $0.uvIndex == nil && $0.precipitationProbability == nil })
    }

    @Test func currentFallsBackToHourlyWhenMissing() async throws {
        let http = FakeHTTPClient()
        http.set(forecastKey, status: 200, json: """
        {"hourly": {"time": [1790481600, 1790485200], "temperature_2m": [7.5, 8.0],
                    "weather_code": [61, 3], "is_day": [0, 1]}}
        """)
        let report = try await OpenMeteoProvider(client: http).fetchReport(for: berlin, now: berlinNow)
        #expect(report.current.temperature == 7.5)
        #expect(report.current.condition == .rain)
        #expect(report.current.isDay == false)
    }

    @Test func emptyPayloadIsDecodingError() async {
        let http = FakeHTTPClient()
        http.set(forecastKey, status: 200, json: "{}")
        await #expect(throws: WeatherError.self) {
            _ = try await OpenMeteoProvider(client: http).fetchReport(for: berlin, now: berlinNow)
        }
    }

    @Test func http429UsesRetryAfterSeconds() async {
        let http = FakeHTTPClient()
        http.set(forecastKey, status: 429, headers: ["Retry-After": "120"], json: "{}")
        await #expect(throws: WeatherError.rateLimited(retryAfter: berlinNow.addingTimeInterval(120))) {
            _ = try await OpenMeteoProvider(client: http).fetchReport(for: berlin, now: berlinNow)
        }
    }

    @Test func http429UsesRetryAfterHTTPDate() async {
        let http = FakeHTTPClient()
        // berlinNow + 300 s = Sun, 27 Sep 2026 04:20:00 GMT
        http.set(forecastKey, status: 429, headers: ["Retry-After": "Sun, 27 Sep 2026 04:20:00 GMT"], json: "{}")
        await #expect(throws: WeatherError.rateLimited(retryAfter: berlinNow.addingTimeInterval(300))) {
            _ = try await OpenMeteoProvider(client: http).fetchReport(for: berlin, now: berlinNow)
        }
    }

    @Test func http429WithoutHeaderBacksOffFifteenMinutes() async {
        let http = FakeHTTPClient()
        http.set(forecastKey, status: 429, json: "{}")
        await #expect(throws: WeatherError.rateLimited(retryAfter: berlinNow.addingTimeInterval(900))) {
            _ = try await OpenMeteoProvider(client: http).fetchReport(for: berlin, now: berlinNow)
        }
    }

    @Test func http400ReasonIsSurfaced() async throws {
        let http = FakeHTTPClient()
        http.set(forecastKey, status: 400,
                 json: #"{"error":true,"reason":"Latitude must be in range of -90 to 90°. Given: 952.0."}"#)
        do {
            _ = try await OpenMeteoProvider(client: http).fetchReport(for: berlin, now: berlinNow)
            Issue.record("expected an error")
        } catch let error as WeatherError {
            guard case .decoding(let detail) = error else { Issue.record("unexpected \(error)"); return }
            #expect(detail.contains("Latitude must be in range"))
            #expect(error.message.contains("Latitude"))
        }
    }

    @Test func http500IsHTTPError() async {
        let http = FakeHTTPClient()
        http.set(forecastKey, status: 503, json: "Service Unavailable")
        await #expect(throws: WeatherError.http(status: 503)) {
            _ = try await OpenMeteoProvider(client: http).fetchReport(for: berlin, now: berlinNow)
        }
    }

    @Test func staleDetection() async throws {
        let http = FakeHTTPClient()
        try http.set(forecastKey, fixture: "weather-openmeteo-berlin")
        let report = try await OpenMeteoProvider(client: http).fetchReport(for: berlin, now: berlinNow)
        #expect(!report.isStale(now: berlinNow))
        #expect(!report.isStale(now: berlinNow.addingTimeInterval(3600)))
        #expect(report.isStale(now: berlinNow.addingTimeInterval(WeatherReport.staleAfter + 1)))
    }
}

// MARK: - Geocoding

@Suite struct WeatherGeocodingTests {
    @Test func decodesCapturedBerlinSearch() async throws {
        let http = FakeHTTPClient()
        try http.set(geocodingKey, fixture: "weather-geocoding-berlin")
        let results = try await OpenMeteoGeocoder(client: http, language: "de").search("  Berlin ")

        #expect(results.count == 10)
        let first = try #require(results.first)
        #expect(first.name == "Berlin")
        #expect(first.region == "State of Berlin, Germany")
        #expect(first.countryCode == "DE")
        #expect(abs(first.latitude - 52.52437) < 0.0001)
        #expect(abs(first.longitude - 13.41053) < 0.0001)
        #expect(first.timeZoneIdentifier == "Europe/Berlin")
        #expect(!first.isCurrentLocation)
        #expect(results[1].region == "New Hampshire, United States")
        #expect(results[1].timeZoneIdentifier == "America/New_York")

        let q = queryItems(try #require(http.requests.first?.url))
        #expect(q["name"] == "Berlin")
        #expect(q["count"] == "10")
        #expect(q["language"] == "de")
        #expect(q["format"] == "json")
    }

    @Test func emptyQueryMakesNoRequest() async throws {
        let http = FakeHTTPClient()
        #expect(try await OpenMeteoGeocoder(client: http).search("   ").isEmpty)
        #expect(http.requests.isEmpty)
    }

    @Test func noMatchesIsEmpty() async throws {
        let http = FakeHTTPClient()
        http.set(geocodingKey, status: 200, json: #"{"generationtime_ms":0.3}"#)
        #expect(try await OpenMeteoGeocoder(client: http).search("Xyzzyq").isEmpty)
    }

    @Test func currentLocationHelper() {
        let zone = TimeZone(identifier: "Asia/Tokyo")!
        let here = OpenMeteoGeocoder.location(named: "Current Location", latitude: 35.68, longitude: 139.69,
                                              timeZone: zone)
        #expect(here.isCurrentLocation)
        #expect(here.timeZoneIdentifier == "Asia/Tokyo")
        #expect(here.countryCode == nil)
    }
}

// MARK: - NWS alerts

@Suite struct WeatherNWSAlertTests {
    @Test func decodesCapturedEmptyFeed() async throws {
        let http = FakeHTTPClient()
        try http.set(alertsKey, fixture: "weather-nws-alerts")
        let alerts = try await NWSAlertProvider(client: http, userAgent: "StatDeck/Test").alerts(for: kansas)
        #expect(alerts == [])

        let request = try #require(http.requests.first)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/geo+json")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "StatDeck/Test")
        #expect(queryItems(try #require(request.url))["point"] == "39.1836,-96.5717")
    }

    @Test func mapsHandMadeAlerts() async throws {
        let http = FakeHTTPClient()
        try http.set(alertsKey, fixture: "weather-nws-alerts-sample")
        let alerts = try #require(try await NWSAlertProvider(client: http).alerts(for: kansas))

        // The "Test" status message is dropped; severe sorts before minor.
        #expect(alerts.map(\.severity) == [.severe, .minor])
        let severe = alerts[0]
        #expect(severe.event == "Severe Thunderstorm Warning")
        #expect(severe.id == "urn:oid:2.49.0.1.840.0.test-severe.001.1")
        #expect(severe.onset == ISO8601DateFormatter().date(from: "2026-09-27T19:05:00Z"))
        #expect(severe.ends == ISO8601DateFormatter().date(from: "2026-09-27T19:45:00Z"))
        #expect(severe.areaDescription == "Riley, KS; Pottawatomie, KS")
        #expect(severe.source == "U.S. National Weather Service")

        let minor = alerts[1]
        #expect(minor.event == "Coastal Flood Advisory")
        #expect(minor.headline?.hasPrefix("Coastal Flood Advisory issued") == true)
        // `ends` is null, so `expires` is used.
        #expect(minor.ends == ISO8601DateFormatter().date(from: "2026-09-27T15:00:00Z"))
    }

    @Test func severityMapping() {
        #expect(NWSAlertProvider.severity(from: "Extreme") == .extreme)
        #expect(NWSAlertProvider.severity(from: "severe") == .severe)
        #expect(NWSAlertProvider.severity(from: "Moderate") == .moderate)
        #expect(NWSAlertProvider.severity(from: "Minor") == .minor)
        #expect(NWSAlertProvider.severity(from: "Unknown") == .unknown)
        #expect(NWSAlertProvider.severity(from: nil) == .unknown)
    }

    @Test func outsideCoverageMakesNoRequest() async throws {
        let http = FakeHTTPClient()
        #expect(try await NWSAlertProvider(client: http).alerts(for: berlin) == nil)
        #expect(http.requests.isEmpty)
    }

    @Test func pointErrorsMeanNoCoverage() async throws {
        let http = FakeHTTPClient()
        http.set(alertsKey, status: 404, json: #"{"title":"Not Found","status":404}"#)
        #expect(try await NWSAlertProvider(client: http).alerts(for: kansas) == nil)
        http.set(alertsKey, status: 400, json: #"{"title":"Invalid Parameter","status":400}"#)
        #expect(try await NWSAlertProvider(client: http).alerts(for: kansas) == nil)
        http.set(alertsKey, status: 500, json: "{}")
        await #expect(throws: WeatherError.http(status: 500)) {
            _ = try await NWSAlertProvider(client: http).alerts(for: kansas)
        }
    }

    @Test func coverageByCountryCodeAndBounds() {
        func place(_ lat: Double, _ lon: Double, _ cc: String?) -> SavedLocation {
            SavedLocation(name: "x", region: nil, countryCode: cc, latitude: lat, longitude: lon,
                          timeZoneIdentifier: "UTC")
        }
        #expect(NWSAlertProvider.covers(place(0, 0, "US")))
        #expect(NWSAlertProvider.covers(place(18.47, -66.11, "PR")))
        #expect(!NWSAlertProvider.covers(place(45.5, -73.6, "CA")))       // Montreal
        #expect(NWSAlertProvider.covers(place(39.74, -104.99, nil)))      // Denver
        #expect(NWSAlertProvider.covers(place(61.22, -149.9, nil)))       // Anchorage
        #expect(NWSAlertProvider.covers(place(52.83, 173.2, nil)))        // Attu, Aleutians
        #expect(NWSAlertProvider.covers(place(21.31, -157.86, nil)))      // Honolulu
        #expect(NWSAlertProvider.covers(place(18.47, -66.11, nil)))       // San Juan
        #expect(!NWSAlertProvider.covers(place(52.52, 13.41, nil)))       // Berlin
        #expect(!NWSAlertProvider.covers(place(19.43, -99.13, nil)))      // Mexico City
    }
}

// MARK: - Cache

@Suite struct WeatherCacheTests {
    private func sampleReport(for id: UUID = UUID(), fetchedAt: Date = berlinNow) throws -> WeatherReport {
        var report = try OpenMeteoProvider.decodeReport(
            try loadFixture("weather-openmeteo-berlin"), location: berlin, now: fetchedAt,
            attribution: "Weather data by Open-Meteo.com (CC BY 4.0)", attributionURL: URL(string: "https://open-meteo.com/"))
        report.locationID = id
        report.alerts = [WeatherAlert(id: "a1", event: "Test", headline: nil, severity: .minor, onset: nil, ends: nil,
                                      areaDescription: nil, source: "U.S. National Weather Service")]
        report.alertCoverage = "U.S. National Weather Service"
        return report
    }

    @Test func roundTripsAcrossInstances() async throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = try sampleReport()
        let b = try sampleReport()

        let cache = WeatherCache(directory: dir)
        #expect(await cache.load().isEmpty)
        await cache.store(a)
        await cache.store(b)

        let reloaded = await WeatherCache(directory: dir).load()
        #expect(reloaded == [a.locationID: a, b.locationID: b])

        let values = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)

        await cache.remove(locationID: a.locationID)
        #expect(await WeatherCache(directory: dir).load().keys.sorted { $0.uuidString < $1.uuidString } == [b.locationID])

        await cache.clear()
        #expect(await cache.load().isEmpty)
        #expect(await WeatherCache(directory: dir).load().isEmpty)
    }

    @Test func corruptFileIsDiscarded() async throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = WeatherCache(directory: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: cache.fileURL)

        #expect(await cache.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: cache.fileURL.path()))

        // Still usable afterwards.
        let report = try sampleReport()
        await cache.store(report)
        #expect(await WeatherCache(directory: dir).load()[report.locationID] == report)
    }
}

// MARK: - Service

@Suite struct WeatherServiceTests {
    private struct Harness {
        let http = FakeHTTPClient()
        let dir = makeTempDirectory()
        let cache: WeatherCache
        let service: WeatherService

        init(alerts: Bool = true) throws {
            cache = WeatherCache(directory: dir)
            service = WeatherService(provider: OpenMeteoProvider(client: http),
                                     alerts: alerts ? NWSAlertProvider(client: http) : nil,
                                     cache: cache, minimumRefreshInterval: 900)
            try http.set(forecastKey, fixture: "weather-openmeteo-berlin")
            try http.set(alertsKey, fixture: "weather-nws-alerts-sample")
        }

        func cleanUp() { try? FileManager.default.removeItem(at: dir) }
    }

    @Test func throttlesRefreshes() async throws {
        let h = try Harness()
        defer { h.cleanUp() }

        var snapshot = await h.service.refresh(locations: [berlin], force: false, now: berlinNow)
        #expect(snapshot.states[berlin.id] == .loaded)
        #expect(snapshot.reports[berlin.id] != nil)
        #expect(snapshot.providerName == "Open-Meteo")
        #expect(h.http.requestCount(forecastKey) == 1)

        snapshot = await h.service.refresh(locations: [berlin], force: false, now: berlinNow.addingTimeInterval(600))
        #expect(h.http.requestCount(forecastKey) == 1)
        #expect(snapshot.states[berlin.id] == .loaded)

        _ = await h.service.refresh(locations: [berlin], force: true, now: berlinNow.addingTimeInterval(601))
        #expect(h.http.requestCount(forecastKey) == 2)

        _ = await h.service.refresh(locations: [berlin], force: false, now: berlinNow.addingTimeInterval(601 + 901))
        #expect(h.http.requestCount(forecastKey) == 3)
    }

    @Test func rateLimitBackoffBlocksRequests() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        h.http.set(forecastKey, status: 429, headers: ["Retry-After": "600"], json: "{}")
        let until = berlinNow.addingTimeInterval(600)

        var snapshot = await h.service.refresh(locations: [berlin, kansas], force: true, now: berlinNow)
        #expect(snapshot.states[berlin.id] == .rateLimited(retryAfter: until))
        #expect(snapshot.states[kansas.id] == .rateLimited(retryAfter: until))
        #expect(h.http.requestCount(forecastKey) == 1)   // stopped after the first 429
        #expect(await h.service.rateLimitBackoff(now: berlinNow) == until)

        try h.http.set(forecastKey, fixture: "weather-openmeteo-berlin")
        snapshot = await h.service.refresh(locations: [berlin, kansas], force: true, now: berlinNow.addingTimeInterval(300))
        #expect(h.http.requestCount(forecastKey) == 1)
        #expect(snapshot.states[berlin.id] == .rateLimited(retryAfter: until))

        snapshot = await h.service.refresh(locations: [berlin, kansas], force: false, now: berlinNow.addingTimeInterval(601))
        #expect(h.http.requestCount(forecastKey) == 3)
        #expect(snapshot.states[berlin.id] == .loaded)
        #expect(snapshot.states[kansas.id] == .loaded)
        #expect(await h.service.rateLimitBackoff(now: berlinNow.addingTimeInterval(601)) == nil)
    }

    @Test func failureKeepsCachedReport() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        var snapshot = await h.service.refresh(locations: [berlin], force: false, now: berlinNow)
        let good = try #require(snapshot.reports[berlin.id])

        h.http.set(forecastKey, status: 500, json: "oops")
        snapshot = await h.service.refresh(locations: [berlin], force: true, now: berlinNow.addingTimeInterval(60))
        #expect(snapshot.reports[berlin.id] == good)
        guard case .failed(let message) = snapshot.states[berlin.id] else {
            Issue.record("expected failed state, got \(String(describing: snapshot.states[berlin.id]))")
            return
        }
        #expect(message.contains("500"))
        #expect(await h.cache.load()[berlin.id] == good)
    }

    @Test func dropsRemovedLocations() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        _ = await h.service.refresh(locations: [berlin, kansas], force: false, now: berlinNow)
        #expect(await h.cache.load().count == 2)

        let snapshot = await h.service.refresh(locations: [kansas], force: false, now: berlinNow.addingTimeInterval(60))
        #expect(Array(snapshot.reports.keys) == [kansas.id])
        #expect(snapshot.states[berlin.id] == nil)
        #expect(Array(await h.cache.load().keys) == [kansas.id])
        #expect(Array(await WeatherCache(directory: h.dir).load().keys) == [kansas.id])
    }

    @Test func alertCoverageAndFailures() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        var snapshot = await h.service.refresh(locations: [berlin, kansas], force: false, now: berlinNow)
        let berlinReport = try #require(snapshot.reports[berlin.id])
        #expect(berlinReport.alerts.isEmpty)
        #expect(berlinReport.alertCoverage == WeatherService.noAlertCoverageMessage)
        let kansasReport = try #require(snapshot.reports[kansas.id])
        #expect(kansasReport.alerts.count == 2)
        #expect(kansasReport.alertCoverage == "U.S. National Weather Service")
        #expect(h.http.requestCount(alertsKey) == 1)   // no NWS request for Berlin

        h.http.set(alertsKey, status: 503, json: "{}")
        snapshot = await h.service.refresh(locations: [kansas], force: true, now: berlinNow.addingTimeInterval(60))
        #expect(snapshot.states[kansas.id] == .loaded)
        let degraded = try #require(snapshot.reports[kansas.id])
        #expect(degraded.alerts.isEmpty)
        #expect(degraded.alertCoverage?.contains("could not be loaded") == true)
        #expect(degraded.fetchedAt == berlinNow.addingTimeInterval(60))
    }

    @Test func noAlertProviderMeansNoCoverage() async throws {
        let h = try Harness(alerts: false)
        defer { h.cleanUp() }
        let snapshot = await h.service.refresh(locations: [kansas], force: false, now: berlinNow)
        #expect(snapshot.reports[kansas.id]?.alertCoverage == WeatherService.noAlertCoverageMessage)
        #expect(h.http.requestCount(alertsKey) == 0)
    }

    @Test func restoresCacheAndThrottlesAgainstIt() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        _ = await h.service.refresh(locations: [berlin], force: false, now: berlinNow)

        let relaunched = WeatherService(provider: OpenMeteoProvider(client: h.http), alerts: nil,
                                        cache: WeatherCache(directory: h.dir))
        #expect(await relaunched.snapshot().reports.isEmpty)
        let restored = await relaunched.restoreFromCache()
        #expect(restored.reports[berlin.id]?.current.temperature == 12.5)

        // Cached report is only 5 minutes old: no request.
        _ = await relaunched.refresh(locations: [berlin], force: false, now: berlinNow.addingTimeInterval(300))
        #expect(h.http.requestCount(forecastKey) == 1)

        await relaunched.clearCache()
        #expect(await relaunched.snapshot().reports.isEmpty)
        #expect(await WeatherCache(directory: h.dir).load().isEmpty)
    }

    @Test func concurrentRefreshesDoNotDuplicateRequests() async throws {
        let h = try Harness()
        defer { h.cleanUp() }
        async let a = h.service.refresh(locations: [berlin], force: false, now: berlinNow)
        async let b = h.service.refresh(locations: [berlin], force: false, now: berlinNow)
        let (sa, sb) = await (a, b)
        #expect(sa.reports[berlin.id] != nil && sb.reports[berlin.id] != nil)
        #expect(h.http.requestCount(forecastKey) == 1)
    }
}

// MARK: - Units

@Suite struct WeatherUnitsTests {
    private func close(_ a: Double, _ b: Double, _ tolerance: Double = 0.001) -> Bool { abs(a - b) < tolerance }

    @Test func conversions() {
        #expect(WeatherUnits.fahrenheit(fromCelsius: 0) == 32)
        #expect(WeatherUnits.fahrenheit(fromCelsius: 100) == 212)
        #expect(WeatherUnits.fahrenheit(fromCelsius: -40) == -40)
        #expect(close(WeatherUnits.mph(fromKmh: 100), 62.137))
        #expect(close(WeatherUnits.metersPerSecond(fromKmh: 36), 10))
        #expect(close(WeatherUnits.inches(fromMillimeters: 25.4), 1))
        #expect(close(WeatherUnits.inHg(fromHectopascals: 1013.25), 29.921))
        #expect(close(WeatherUnits.miles(fromMeters: 1609.344), 1))
    }

    @Test(arguments: [
        (0.0, "N"), (11.24, "N"), (11.26, "NNE"), (22.5, "NNE"), (45, "NE"), (67.5, "ENE"), (90, "E"),
        (112.5, "ESE"), (135, "SE"), (157.5, "SSE"), (180, "S"), (202.5, "SSW"), (225, "SW"), (247.5, "WSW"),
        (270, "W"), (292.5, "WNW"), (315, "NW"), (337.5, "NNW"), (348.76, "N"), (360, "N"), (-90, "W"), (450, "E"),
    ])
    func compassPoints(degrees: Double, expected: String) {
        #expect(WeatherUnits.compassPoint(degrees: degrees) == expected)
    }

    @Test func compassPointRejectsNonFinite() {
        #expect(WeatherUnits.compassPoint(degrees: .nan) == "")
        #expect(WeatherUnits.compassPoint(degrees: .infinity) == "")
    }

    @Test func errorMessagesAreReadable() {
        #expect(WeatherError.http(status: 502).message.contains("502"))
        #expect(WeatherError.network("offline").message.contains("offline"))
        #expect(WeatherError.notConfigured("Pick a provider").message == "Pick a provider")
        #expect(!WeatherError.rateLimited(retryAfter: nil).message.isEmpty)
        #expect(WeatherError.decoding("bad").localizedDescription.contains("bad"))
    }
}
