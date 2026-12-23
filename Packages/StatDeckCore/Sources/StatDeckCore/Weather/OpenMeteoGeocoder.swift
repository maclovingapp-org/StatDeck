import Foundation

/// Place search via the keyless Open-Meteo geocoding API (GeoNames data).
public struct OpenMeteoGeocoder: GeocodingProvider {
    public static let defaultBaseURL = URL(string: "https://geocoding-api.open-meteo.com/v1/search")!

    private let client: any HTTPClient
    private let baseURL: URL
    private let language: String

    /// `language` defaults to the user's preferred language code (e.g. "en", "de").
    public init(client: any HTTPClient = URLSessionHTTPClient(), baseURL: URL = OpenMeteoGeocoder.defaultBaseURL,
                language: String? = nil) {
        self.client = client
        self.baseURL = baseURL
        self.language = language ?? Self.preferredLanguageCode()
    }

    static func preferredLanguageCode() -> String {
        guard let preferred = Locale.preferredLanguages.first,
              let code = Locale(identifier: preferred).language.languageCode?.identifier,
              !code.isEmpty else { return "en" }
        return code.lowercased()
    }

    public func requestURL(for query: String) -> URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "name", value: query),
            URLQueryItem(name: "count", value: "10"),
            URLQueryItem(name: "language", value: language),
            URLQueryItem(name: "format", value: "json"),
        ]
        return components.url!
    }

    public func search(_ query: String) async throws -> [SavedLocation] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let request = WeatherHTTP.request(url: requestURL(for: trimmed), accept: "application/json", userAgent: nil)
        let (data, response) = try await client.data(for: request)
        try WeatherHTTP.throwIfRateLimited(response, now: Date())
        guard (200..<300).contains(response.statusCode) else {
            if let reason = OpenMeteoProvider.errorReason(in: data) {
                throw WeatherError.decoding(String(localized: "Open-Meteo rejected the search: \(reason)"))
            }
            throw WeatherError.http(status: response.statusCode)
        }
        return try Self.decodeResults(data)
    }

    static func decodeResults(_ data: Data) throws -> [SavedLocation] {
        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw WeatherError.decoding(String(localized: "Unexpected search result format."))
        }
        // A query with no matches omits "results" entirely.
        return (payload.results ?? []).compactMap { $0 }.compactMap { result in
            guard let name = result.name, let lat = result.latitude, let lon = result.longitude else { return nil }
            var regionParts: [String] = []
            for part in [result.admin1, result.country] {
                if let part, !part.isEmpty, part != name, !regionParts.contains(part) { regionParts.append(part) }
            }
            let zone = result.timezone.flatMap { TimeZone(identifier: $0) } ?? Self.approximateZone(longitude: lon)
            return SavedLocation(name: name, region: regionParts.isEmpty ? nil : regionParts.joined(separator: ", "),
                                 countryCode: result.countryCode?.uppercased(), latitude: lat, longitude: lon,
                                 timeZoneIdentifier: zone.identifier)
        }
    }

    /// Nautical time zone from longitude; only used when the API omits the IANA zone.
    static func approximateZone(longitude: Double) -> TimeZone {
        let hours = max(-12, min(14, Int((longitude / 15).rounded())))
        return TimeZone(secondsFromGMT: hours * 3600) ?? TimeZone(identifier: "UTC")!
    }

    /// Builds an entry for the device's own position (e.g. from Core Location + reverse geocoding).
    public static func location(named name: String, latitude: Double, longitude: Double,
                                timeZone: TimeZone = .current, region: String? = nil,
                                countryCode: String? = nil) -> SavedLocation {
        SavedLocation(name: name, region: region, countryCode: countryCode?.uppercased(), latitude: latitude,
                      longitude: longitude, timeZoneIdentifier: timeZone.identifier, isCurrentLocation: true)
    }

    struct Payload: Decodable {
        var results: [Result?]?

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            results = c.weatherLenient([Result?].self, forKey: .results)
        }
        enum CodingKeys: String, CodingKey { case results }

        struct Result: Decodable {
            var name: String?
            var latitude: Double?
            var longitude: Double?
            var countryCode: String?
            var country: String?
            var admin1: String?
            var timezone: String?

            enum CodingKeys: String, CodingKey {
                case name, latitude, longitude, country, admin1, timezone
                case countryCode = "country_code"
            }

            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                name = c.weatherLenient(String.self, forKey: .name)
                latitude = c.weatherLenient(Double.self, forKey: .latitude)
                longitude = c.weatherLenient(Double.self, forKey: .longitude)
                countryCode = c.weatherLenient(String.self, forKey: .countryCode)
                country = c.weatherLenient(String.self, forKey: .country)
                admin1 = c.weatherLenient(String.self, forKey: .admin1)
                timezone = c.weatherLenient(String.self, forKey: .timezone)
            }
        }
    }
}
