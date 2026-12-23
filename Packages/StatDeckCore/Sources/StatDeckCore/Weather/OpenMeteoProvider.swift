import Foundation

/// Forecast provider backed by the keyless Open-Meteo API (https://open-meteo.com/).
/// Note: the free API is licensed for non-commercial use; data is CC BY 4.0 and must be attributed.
public struct OpenMeteoProvider: WeatherProvider {
    public static let defaultBaseURL = URL(string: "https://api.open-meteo.com/v1/forecast")!
    public static let forecastDays = 14
    public static let hourlyWindow = 48

    static let currentVariables = [
        "temperature_2m", "relative_humidity_2m", "apparent_temperature", "is_day", "precipitation",
        "weather_code", "cloud_cover", "pressure_msl", "wind_speed_10m", "wind_direction_10m",
        "wind_gusts_10m", "dew_point_2m", "visibility", "uv_index",
    ]
    static let hourlyVariables = [
        "temperature_2m", "precipitation_probability", "precipitation", "weather_code", "cloud_cover",
        "wind_speed_10m", "uv_index", "is_day",
    ]
    static let dailyVariables = [
        "weather_code", "temperature_2m_max", "temperature_2m_min", "precipitation_sum",
        "precipitation_probability_max", "sunrise", "sunset", "uv_index_max", "wind_speed_10m_max",
        "wind_gusts_10m_max", "wind_direction_10m_dominant",
    ]

    public let name = "Open-Meteo"
    public let attribution = "Weather data by Open-Meteo.com (CC BY 4.0)"
    public let attributionURL: URL? = URL(string: "https://open-meteo.com/")

    private let client: any HTTPClient
    private let baseURL: URL

    public init(client: any HTTPClient = URLSessionHTTPClient(), baseURL: URL = OpenMeteoProvider.defaultBaseURL) {
        self.client = client
        self.baseURL = baseURL
    }

    public func requestURL(for location: SavedLocation) -> URL {
        let zone = TimeZone(identifier: location.timeZoneIdentifier) != nil ? location.timeZoneIdentifier : "auto"
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", location.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", location.longitude)),
            URLQueryItem(name: "current", value: Self.currentVariables.joined(separator: ",")),
            URLQueryItem(name: "hourly", value: Self.hourlyVariables.joined(separator: ",")),
            URLQueryItem(name: "daily", value: Self.dailyVariables.joined(separator: ",")),
            URLQueryItem(name: "temperature_unit", value: "celsius"),
            URLQueryItem(name: "wind_speed_unit", value: "kmh"),
            URLQueryItem(name: "precipitation_unit", value: "mm"),
            URLQueryItem(name: "timezone", value: zone),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "forecast_days", value: String(Self.forecastDays)),
        ]
        return components.url!
    }

    public func fetchReport(for location: SavedLocation, now: Date) async throws -> WeatherReport {
        let request = WeatherHTTP.request(url: requestURL(for: location), accept: "application/json", userAgent: nil)
        let (data, response) = try await client.data(for: request)
        try WeatherHTTP.throwIfRateLimited(response, now: now)
        guard (200..<300).contains(response.statusCode) else {
            if let reason = Self.errorReason(in: data) {
                throw WeatherError.decoding(String(localized: "Open-Meteo rejected the request: \(reason)"))
            }
            throw WeatherError.http(status: response.statusCode)
        }
        return try Self.decodeReport(data, location: location, now: now,
                                     attribution: attribution, attributionURL: attributionURL)
    }

    // MARK: - Decoding

    static func errorReason(in data: Data) -> String? {
        struct APIError: Decodable { var error: Bool?; var reason: String? }
        guard let decoded = try? JSONDecoder().decode(APIError.self, from: data), decoded.error == true else { return nil }
        return decoded.reason ?? String(localized: "unknown reason")
    }

    /// Converts an Open-Meteo forecast payload into a report. Missing variables become nil; only the
    /// current temperature is mandatory (falling back to the current hour's hourly value).
    static func decodeReport(_ data: Data, location: SavedLocation, now: Date,
                             attribution: String, attributionURL: URL?) throws -> WeatherReport {
        if let reason = errorReason(in: data) {
            throw WeatherError.decoding(String(localized: "Open-Meteo rejected the request: \(reason)"))
        }
        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw WeatherError.decoding(String(localized: "Unexpected forecast format."))
        }

        let daily = payload.daily.map(makeDaily) ?? []
        let allHourly = payload.hourly.map { makeHourly($0, daily: daily) } ?? []
        let hourly = trimHourly(allHourly, now: now)

        let currentHour = allHourly.last(where: { $0.time <= now }) ?? allHourly.first
        let c = payload.current
        guard let temperature = c?.temperature ?? currentHour?.temperature else {
            throw WeatherError.decoding(String(localized: "The forecast has no current temperature."))
        }
        let time = c?.time.map { Date(timeIntervalSince1970: $0) } ?? now
        let condition = c?.weatherCode.map { WeatherCondition(wmoCode: Int($0)) } ?? currentHour?.condition ?? .unknown
        let isDay = c?.isDay.map { $0 != 0 } ?? currentHour?.isDay ?? isDaytime(at: time, daily: daily) ?? true
        let current = CurrentWeather(
            time: time, temperature: temperature, apparentTemperature: c?.apparentTemperature,
            condition: condition, isDay: isDay, humidity: c?.humidity, dewPoint: c?.dewPoint,
            precipitation: c?.precipitation, cloudCover: c?.cloudCover ?? currentHour?.cloudCover,
            pressure: c?.pressure, visibility: c?.visibility, windSpeed: c?.windSpeed ?? currentHour?.windSpeed,
            windGust: c?.windGust, windDirection: c?.windDirection, uvIndex: c?.uvIndex ?? currentHour?.uvIndex)

        return WeatherReport(locationID: location.id, fetchedAt: now, current: current, hourly: hourly, daily: daily,
                             alerts: [], alertCoverage: nil, attribution: attribution, attributionURL: attributionURL)
    }

    /// Keeps the hour containing `now` and the following hours, at most 48 entries.
    static func trimHourly(_ hours: [HourlyForecast], now: Date) -> [HourlyForecast] {
        Array(hours.filter { $0.time.addingTimeInterval(3600) > now }.sorted { $0.time < $1.time }.prefix(hourlyWindow))
    }

    private static func makeHourly(_ h: Payload.Hourly, daily: [DailyForecast]) -> [HourlyForecast] {
        guard let times = h.time else { return [] }
        var result: [HourlyForecast] = []
        result.reserveCapacity(times.count)
        for (i, rawTime) in times.enumerated() {
            guard let rawTime, let temperature = h.temperature[safe: i] else { continue }
            let time = Date(timeIntervalSince1970: rawTime)
            let isDay = h.isDay[safe: i].map { $0 != 0 } ?? isDaytime(at: time, daily: daily) ?? true
            result.append(HourlyForecast(
                time: time, temperature: temperature,
                condition: h.weatherCode[safe: i].map { WeatherCondition(wmoCode: Int($0)) } ?? .unknown,
                isDay: isDay, precipitationProbability: h.precipitationProbability[safe: i],
                precipitation: h.precipitation[safe: i], cloudCover: h.cloudCover[safe: i],
                windSpeed: h.windSpeed[safe: i], uvIndex: h.uvIndex[safe: i]))
        }
        return result
    }

    private static func makeDaily(_ d: Payload.Daily) -> [DailyForecast] {
        guard let times = d.time else { return [] }
        var result: [DailyForecast] = []
        for (i, rawTime) in times.enumerated() {
            guard let rawTime, let high = d.temperatureMax[safe: i], let low = d.temperatureMin[safe: i] else { continue }
            result.append(DailyForecast(
                date: Date(timeIntervalSince1970: rawTime), high: high, low: low,
                condition: d.weatherCode[safe: i].map { WeatherCondition(wmoCode: Int($0)) } ?? .unknown,
                precipitationProbability: d.precipitationProbabilityMax[safe: i],
                precipitationSum: d.precipitationSum[safe: i], windSpeedMax: d.windSpeedMax[safe: i],
                windGustMax: d.windGustsMax[safe: i], windDirectionDominant: d.windDirectionDominant[safe: i],
                uvIndexMax: d.uvIndexMax[safe: i],
                sunrise: d.sunrise[safe: i].map { Date(timeIntervalSince1970: $0) },
                sunset: d.sunset[safe: i].map { Date(timeIntervalSince1970: $0) }))
        }
        return result
    }

    /// Day/night from the daily sunrise/sunset table, used only when `is_day` is missing.
    private static func isDaytime(at time: Date, daily: [DailyForecast]) -> Bool? {
        guard let day = daily.last(where: { $0.date <= time }),
              let sunrise = day.sunrise, let sunset = day.sunset else { return nil }
        return time >= sunrise && time < sunset
    }

    // MARK: - Wire format (every field optional so omitted variables never fail the report)

    struct Payload: Decodable {
        var current: Current?
        var hourly: Hourly?
        var daily: Daily?

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            current = c.weatherLenient(Current.self, forKey: .current)
            hourly = c.weatherLenient(Hourly.self, forKey: .hourly)
            daily = c.weatherLenient(Daily.self, forKey: .daily)
        }
        enum CodingKeys: String, CodingKey { case current, hourly, daily }

        struct Current: Decodable {
            var time, temperature, humidity, apparentTemperature, isDay, precipitation, weatherCode, cloudCover,
                pressure, windSpeed, windDirection, windGust, dewPoint, visibility, uvIndex: Double?

            enum CodingKeys: String, CodingKey {
                case time, precipitation, visibility
                case temperature = "temperature_2m", humidity = "relative_humidity_2m"
                case apparentTemperature = "apparent_temperature", isDay = "is_day", weatherCode = "weather_code"
                case cloudCover = "cloud_cover", pressure = "pressure_msl", windSpeed = "wind_speed_10m"
                case windDirection = "wind_direction_10m", windGust = "wind_gusts_10m", dewPoint = "dew_point_2m"
                case uvIndex = "uv_index"
            }

            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                func v(_ key: CodingKeys) -> Double? { c.weatherLenient(Double.self, forKey: key) }
                time = v(.time); temperature = v(.temperature); humidity = v(.humidity)
                apparentTemperature = v(.apparentTemperature); isDay = v(.isDay); precipitation = v(.precipitation)
                weatherCode = v(.weatherCode); cloudCover = v(.cloudCover); pressure = v(.pressure)
                windSpeed = v(.windSpeed); windDirection = v(.windDirection); windGust = v(.windGust)
                dewPoint = v(.dewPoint); visibility = v(.visibility); uvIndex = v(.uvIndex)
            }
        }

        struct Hourly: Decodable {
            var time: [Double?]?
            var temperature, precipitationProbability, precipitation, weatherCode, cloudCover, windSpeed, uvIndex,
                isDay: [Double?]?

            enum CodingKeys: String, CodingKey {
                case time, precipitation
                case temperature = "temperature_2m", precipitationProbability = "precipitation_probability"
                case weatherCode = "weather_code", cloudCover = "cloud_cover", windSpeed = "wind_speed_10m"
                case uvIndex = "uv_index", isDay = "is_day"
            }

            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                func v(_ key: CodingKeys) -> [Double?]? { c.weatherLenient([Double?].self, forKey: key) }
                time = v(.time); temperature = v(.temperature); precipitationProbability = v(.precipitationProbability)
                precipitation = v(.precipitation); weatherCode = v(.weatherCode); cloudCover = v(.cloudCover)
                windSpeed = v(.windSpeed); uvIndex = v(.uvIndex); isDay = v(.isDay)
            }
        }

        struct Daily: Decodable {
            var time: [Double?]?
            var weatherCode, temperatureMax, temperatureMin, precipitationSum, precipitationProbabilityMax, sunrise,
                sunset, uvIndexMax, windSpeedMax, windGustsMax, windDirectionDominant: [Double?]?

            enum CodingKeys: String, CodingKey {
                case time, sunrise, sunset
                case weatherCode = "weather_code", temperatureMax = "temperature_2m_max"
                case temperatureMin = "temperature_2m_min", precipitationSum = "precipitation_sum"
                case precipitationProbabilityMax = "precipitation_probability_max", uvIndexMax = "uv_index_max"
                case windSpeedMax = "wind_speed_10m_max", windGustsMax = "wind_gusts_10m_max"
                case windDirectionDominant = "wind_direction_10m_dominant"
            }

            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                func v(_ key: CodingKeys) -> [Double?]? { c.weatherLenient([Double?].self, forKey: key) }
                time = v(.time); weatherCode = v(.weatherCode); temperatureMax = v(.temperatureMax)
                temperatureMin = v(.temperatureMin); precipitationSum = v(.precipitationSum)
                precipitationProbabilityMax = v(.precipitationProbabilityMax); sunrise = v(.sunrise)
                sunset = v(.sunset); uvIndexMax = v(.uvIndexMax); windSpeedMax = v(.windSpeedMax)
                windGustsMax = v(.windGustsMax); windDirectionDominant = v(.windDirectionDominant)
            }
        }
    }
}

extension Optional where Wrapped == [Double?] {
    /// Element `i` of an optional array of optionals, flattened; nil when absent or out of range.
    fileprivate subscript(safe index: Int) -> Double? {
        guard case .some(let array) = self, array.indices.contains(index) else { return nil }
        return array[index]
    }
}
