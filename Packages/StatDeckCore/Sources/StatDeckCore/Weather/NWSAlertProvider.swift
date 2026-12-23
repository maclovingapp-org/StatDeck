import Foundation

/// Active watches/warnings/advisories from the U.S. National Weather Service (api.weather.gov).
/// Keyless; NWS asks clients to identify themselves with a User-Agent.
public struct NWSAlertProvider: WeatherAlertProvider {
    public static let defaultBaseURL = URL(string: "https://api.weather.gov")!
    public static let source = "U.S. National Weather Service"

    /// ISO 3166 codes NWS issues alerts for: the United States and its territories.
    static let coveredCountryCodes: Set<String> = ["US", "PR", "VI", "GU", "AS", "MP", "UM"]

    public var sourceName: String { Self.source }

    private let client: any HTTPClient
    private let baseURL: URL
    private let userAgent: String

    public init(client: any HTTPClient = URLSessionHTTPClient(), baseURL: URL = NWSAlertProvider.defaultBaseURL,
                userAgent: String = URLSessionHTTPClient.defaultUserAgent) {
        self.client = client
        self.baseURL = baseURL
        self.userAgent = userAgent
    }

    /// Whether NWS can be expected to cover the location. Uses the country code when known,
    /// otherwise rough bounding boxes for CONUS, Alaska (incl. Aleutians), Hawaii and Puerto Rico/USVI.
    public static func covers(_ location: SavedLocation) -> Bool {
        if let code = location.countryCode?.uppercased(), !code.isEmpty {
            return coveredCountryCodes.contains(code)
        }
        let lat = location.latitude, lon = location.longitude
        let boxes: [(ClosedRange<Double>, ClosedRange<Double>)] = [
            (24.3...49.5, -125.0 ... -66.8),   // contiguous U.S.
            (51.0...71.6, -180.0 ... -129.9),  // Alaska
            (51.0...55.0, 172.0...180.0),      // western Aleutians
            (18.8...22.4, -160.7 ... -154.7),  // Hawaii
            (17.6...18.6, -68.0 ... -64.5),    // Puerto Rico & U.S. Virgin Islands
        ]
        return boxes.contains { $0.0.contains(lat) && $0.1.contains(lon) }
    }

    public func requestURL(for location: SavedLocation) -> URL {
        var components = URLComponents(url: baseURL.appending(path: "alerts/active"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(
            name: "point", value: String(format: "%.4f,%.4f", location.latitude, location.longitude))]
        return components.url!
    }

    public func alerts(for location: SavedLocation) async throws -> [WeatherAlert]? {
        guard Self.covers(location) else { return nil }
        let request = WeatherHTTP.request(url: requestURL(for: location), accept: "application/geo+json",
                                          userAgent: userAgent)
        let (data, response) = try await client.data(for: request)
        try WeatherHTTP.throwIfRateLimited(response, now: Date())
        switch response.statusCode {
        case 200..<300: return try Self.decodeAlerts(data)
        case 400, 404: return nil   // point outside NWS forecast area
        default: throw WeatherError.http(status: response.statusCode)
        }
    }

    static func severity(from cap: String?) -> WeatherAlert.Severity {
        switch cap?.lowercased() {
        case "extreme": .extreme
        case "severe": .severe
        case "moderate": .moderate
        case "minor": .minor
        default: .unknown
        }
    }

    static func decodeAlerts(_ data: Data) throws -> [WeatherAlert] {
        let collection: FeatureCollection
        do {
            collection = try JSONDecoder().decode(FeatureCollection.self, from: data)
        } catch {
            throw WeatherError.decoding(String(localized: "Unexpected alert feed format."))
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func date(_ string: String?) -> Date? {
            guard let string else { return nil }
            return plain.date(from: string) ?? fractional.date(from: string)
        }

        var seen = Set<String>()
        var alerts: [WeatherAlert] = []
        for feature in collection.features ?? [] {
            guard let p = feature?.properties, let event = p.event, !event.isEmpty else { continue }
            if let status = p.status, status.caseInsensitiveCompare("Actual") != .orderedSame { continue }
            if p.messageType?.caseInsensitiveCompare("Cancel") == .orderedSame { continue }
            let id = p.id ?? feature?.id ?? "\(event)-\(p.onset ?? p.effective ?? "")"
            guard seen.insert(id).inserted else { continue }
            alerts.append(WeatherAlert(
                id: id, event: event, headline: p.headline, severity: severity(from: p.severity),
                onset: date(p.onset) ?? date(p.effective), ends: date(p.ends) ?? date(p.expires),
                areaDescription: p.areaDesc, source: source))
        }
        let rank: [WeatherAlert.Severity: Int] = [.extreme: 0, .severe: 1, .moderate: 2, .minor: 3, .unknown: 4]
        return alerts.sorted {
            let (l, r) = (rank[$0.severity] ?? 5, rank[$1.severity] ?? 5)
            if l != r { return l < r }
            return ($0.onset ?? .distantPast) < ($1.onset ?? .distantPast)
        }
    }

    struct FeatureCollection: Decodable {
        var features: [Feature?]?

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            features = c.weatherLenient([Feature?].self, forKey: .features)
        }
        enum CodingKeys: String, CodingKey { case features }
    }

    struct Feature: Decodable {
        var id: String?
        var properties: Properties?

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = c.weatherLenient(String.self, forKey: .id)
            properties = c.weatherLenient(Properties.self, forKey: .properties)
        }
        enum CodingKeys: String, CodingKey { case id, properties }
    }

    struct Properties: Decodable {
        var id, event, headline, severity, onset, effective, ends, expires, areaDesc, status, messageType: String?

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func s(_ key: CodingKeys) -> String? { c.weatherLenient(String.self, forKey: key) }
            id = s(.id); event = s(.event); headline = s(.headline); severity = s(.severity); onset = s(.onset)
            effective = s(.effective); ends = s(.ends); expires = s(.expires); areaDesc = s(.areaDesc)
            status = s(.status); messageType = s(.messageType)
        }
        enum CodingKeys: String, CodingKey {
            case id, event, headline, severity, onset, effective, ends, expires, areaDesc, status, messageType
        }
    }
}
