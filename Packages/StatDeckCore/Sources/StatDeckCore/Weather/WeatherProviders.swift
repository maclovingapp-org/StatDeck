import Foundation

/// A forecast source. Implementations must be credential-free and return metric values.
public protocol WeatherProvider: Sendable {
    var name: String { get }
    var attribution: String { get }
    var attributionURL: URL? { get }
    /// `now` anchors the hourly window (next 48 h) and rate-limit back-off calculation.
    func fetchReport(for location: SavedLocation, now: Date) async throws -> WeatherReport
}

/// Place-name search used when the user adds a location.
public protocol GeocodingProvider: Sendable {
    func search(_ query: String) async throws -> [SavedLocation]
}

/// Official severe-weather alert feed.
public protocol WeatherAlertProvider: Sendable {
    /// Attribution shown next to alerts and used as the report's `alertCoverage`.
    var sourceName: String { get }
    /// `nil` means this provider has no coverage for the location (not an error).
    func alerts(for location: SavedLocation) async throws -> [WeatherAlert]?
}

extension WeatherAlertProvider {
    public var sourceName: String { String(localized: "Official weather alerts") }
}
