import Foundation

/// A place the user saved for weather, clocks and astronomy. Coordinates are stored locally
/// only and never sent anywhere except the weather provider the user enabled.
public struct SavedLocation: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var name: String
    public var region: String?        // admin area / country for disambiguation
    public var countryCode: String?
    public var latitude: Double
    public var longitude: Double
    public var timeZoneIdentifier: String
    public var isCurrentLocation: Bool

    public init(id: UUID = UUID(), name: String, region: String?, countryCode: String?, latitude: Double,
                longitude: Double, timeZoneIdentifier: String, isCurrentLocation: Bool = false) {
        self.id = id; self.name = name; self.region = region; self.countryCode = countryCode
        self.latitude = latitude; self.longitude = longitude; self.timeZoneIdentifier = timeZoneIdentifier
        self.isCurrentLocation = isCurrentLocation
    }

    public var timeZone: TimeZone { TimeZone(identifier: timeZoneIdentifier) ?? .current }
}

/// WMO weather interpretation code family, used for symbols and plain-language labels.
public enum WeatherCondition: String, Sendable, Hashable, Codable, CaseIterable {
    case clear, mostlyClear, partlyCloudy, cloudy, fog, drizzle, freezingDrizzle, rain, heavyRain,
         freezingRain, snow, heavySnow, sleet, showers, snowShowers, thunderstorm, hail, unknown

    public var displayName: String {
        switch self {
        case .clear: String(localized: "Clear")
        case .mostlyClear: String(localized: "Mostly clear")
        case .partlyCloudy: String(localized: "Partly cloudy")
        case .cloudy: String(localized: "Cloudy")
        case .fog: String(localized: "Fog")
        case .drizzle: String(localized: "Drizzle")
        case .freezingDrizzle: String(localized: "Freezing drizzle")
        case .rain: String(localized: "Rain")
        case .heavyRain: String(localized: "Heavy rain")
        case .freezingRain: String(localized: "Freezing rain")
        case .snow: String(localized: "Snow")
        case .heavySnow: String(localized: "Heavy snow")
        case .sleet: String(localized: "Sleet")
        case .showers: String(localized: "Showers")
        case .snowShowers: String(localized: "Snow showers")
        case .thunderstorm: String(localized: "Thunderstorm")
        case .hail: String(localized: "Thunderstorm with hail")
        case .unknown: String(localized: "Unknown")
        }
    }

    /// SF Symbol name. `isDay` selects sun or moon variants.
    public func symbolName(isDay: Bool) -> String {
        switch self {
        case .clear: isDay ? "sun.max.fill" : "moon.stars.fill"
        case .mostlyClear: isDay ? "sun.min.fill" : "moon.fill"
        case .partlyCloudy: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: "cloud.fill"
        case .fog: "cloud.fog.fill"
        case .drizzle, .freezingDrizzle: "cloud.drizzle.fill"
        case .rain, .freezingRain: "cloud.rain.fill"
        case .heavyRain: "cloud.heavyrain.fill"
        case .snow, .snowShowers: "cloud.snow.fill"
        case .heavySnow: "snowflake"
        case .sleet: "cloud.sleet.fill"
        case .showers: isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case .thunderstorm: "cloud.bolt.rain.fill"
        case .hail: "cloud.hail.fill"
        case .unknown: "questionmark.circle"
        }
    }

    /// Maps a WMO 4677 weather code (as used by Open-Meteo) to a condition.
    public init(wmoCode: Int) {
        switch wmoCode {
        case 0: self = .clear
        case 1: self = .mostlyClear
        case 2: self = .partlyCloudy
        case 3: self = .cloudy
        case 45, 48: self = .fog
        case 51, 53, 55: self = .drizzle
        case 56, 57: self = .freezingDrizzle
        case 61, 63: self = .rain
        case 65: self = .heavyRain
        case 66, 67: self = .freezingRain
        case 71, 73, 77: self = .snow
        case 75: self = .heavySnow
        case 80, 81, 82: self = .showers
        case 85, 86: self = .snowShowers
        case 95: self = .thunderstorm
        case 96, 99: self = .hail
        default: self = .unknown
        }
    }
}

/// All values are metric (°C, km/h, mm, hPa, metres). Conversion happens at presentation.
public struct CurrentWeather: Sendable, Hashable, Codable {
    public var time: Date
    public var temperature: Double
    public var apparentTemperature: Double?
    public var condition: WeatherCondition
    public var isDay: Bool
    public var humidity: Double?            // percent 0...100
    public var dewPoint: Double?
    public var precipitation: Double?       // mm in the last hour
    public var cloudCover: Double?          // percent
    public var pressure: Double?            // hPa, mean sea level
    public var visibility: Double?          // metres
    public var windSpeed: Double?           // km/h
    public var windGust: Double?            // km/h
    public var windDirection: Double?       // degrees, meteorological (from)
    public var uvIndex: Double?

    public init(time: Date, temperature: Double, apparentTemperature: Double?, condition: WeatherCondition, isDay: Bool,
                humidity: Double?, dewPoint: Double?, precipitation: Double?, cloudCover: Double?, pressure: Double?,
                visibility: Double?, windSpeed: Double?, windGust: Double?, windDirection: Double?, uvIndex: Double?) {
        self.time = time; self.temperature = temperature; self.apparentTemperature = apparentTemperature
        self.condition = condition; self.isDay = isDay; self.humidity = humidity; self.dewPoint = dewPoint
        self.precipitation = precipitation; self.cloudCover = cloudCover; self.pressure = pressure
        self.visibility = visibility; self.windSpeed = windSpeed; self.windGust = windGust
        self.windDirection = windDirection; self.uvIndex = uvIndex
    }
}

public struct HourlyForecast: Sendable, Hashable, Codable, Identifiable {
    public var id: Date { time }
    public var time: Date
    public var temperature: Double
    public var condition: WeatherCondition
    public var isDay: Bool
    public var precipitationProbability: Double?  // percent
    public var precipitation: Double?             // mm
    public var cloudCover: Double?
    public var windSpeed: Double?
    public var uvIndex: Double?

    public init(time: Date, temperature: Double, condition: WeatherCondition, isDay: Bool,
                precipitationProbability: Double?, precipitation: Double?, cloudCover: Double?,
                windSpeed: Double?, uvIndex: Double?) {
        self.time = time; self.temperature = temperature; self.condition = condition; self.isDay = isDay
        self.precipitationProbability = precipitationProbability; self.precipitation = precipitation
        self.cloudCover = cloudCover; self.windSpeed = windSpeed; self.uvIndex = uvIndex
    }
}

public struct DailyForecast: Sendable, Hashable, Codable, Identifiable {
    public var id: Date { date }
    public var date: Date                 // local midnight in the location's zone
    public var high: Double
    public var low: Double
    public var condition: WeatherCondition
    public var precipitationProbability: Double?
    public var precipitationSum: Double?
    public var windSpeedMax: Double?
    public var windGustMax: Double?
    public var windDirectionDominant: Double?
    public var uvIndexMax: Double?
    public var sunrise: Date?
    public var sunset: Date?

    public init(date: Date, high: Double, low: Double, condition: WeatherCondition, precipitationProbability: Double?,
                precipitationSum: Double?, windSpeedMax: Double?, windGustMax: Double?, windDirectionDominant: Double?,
                uvIndexMax: Double?, sunrise: Date?, sunset: Date?) {
        self.date = date; self.high = high; self.low = low; self.condition = condition
        self.precipitationProbability = precipitationProbability; self.precipitationSum = precipitationSum
        self.windSpeedMax = windSpeedMax; self.windGustMax = windGustMax
        self.windDirectionDominant = windDirectionDominant; self.uvIndexMax = uvIndexMax
        self.sunrise = sunrise; self.sunset = sunset
    }
}

public struct WeatherAlert: Sendable, Hashable, Codable, Identifiable {
    public enum Severity: String, Sendable, Hashable, Codable, CaseIterable {
        case extreme, severe, moderate, minor, unknown

        public var displayName: String {
            switch self {
            case .extreme: String(localized: "Extreme")
            case .severe: String(localized: "Severe")
            case .moderate: String(localized: "Moderate")
            case .minor: String(localized: "Minor")
            case .unknown: String(localized: "Advisory")
            }
        }
    }
    public var id: String
    public var event: String
    public var headline: String?
    public var severity: Severity
    public var onset: Date?
    public var ends: Date?
    public var areaDescription: String?
    public var source: String            // attribution, e.g. "U.S. National Weather Service"

    public init(id: String, event: String, headline: String?, severity: Severity, onset: Date?, ends: Date?,
                areaDescription: String?, source: String) {
        self.id = id; self.event = event; self.headline = headline; self.severity = severity; self.onset = onset
        self.ends = ends; self.areaDescription = areaDescription; self.source = source
    }
}

public struct WeatherReport: Sendable, Hashable, Codable {
    public var locationID: UUID
    public var fetchedAt: Date
    public var current: CurrentWeather
    public var hourly: [HourlyForecast]
    public var daily: [DailyForecast]
    public var alerts: [WeatherAlert]
    /// Whether an alert feed covers this location at all (nil = provider has none).
    public var alertCoverage: String?
    public var attribution: String
    public var attributionURL: URL?

    public init(locationID: UUID, fetchedAt: Date, current: CurrentWeather, hourly: [HourlyForecast],
                daily: [DailyForecast], alerts: [WeatherAlert], alertCoverage: String?, attribution: String,
                attributionURL: URL?) {
        self.locationID = locationID; self.fetchedAt = fetchedAt; self.current = current; self.hourly = hourly
        self.daily = daily; self.alerts = alerts; self.alertCoverage = alertCoverage; self.attribution = attribution
        self.attributionURL = attributionURL
    }

    /// Reports older than this are shown as stale.
    public static let staleAfter: TimeInterval = 2 * 3600

    public func isStale(now: Date) -> Bool { now.timeIntervalSince(fetchedAt) > Self.staleAfter }
}

public enum WeatherFetchState: Sendable, Hashable {
    case idle
    case loading
    case loaded
    case rateLimited(retryAfter: Date)
    case failed(String)
    case notConfigured(String)
}

public struct WeatherSnapshot: Sendable, Hashable {
    public var reports: [UUID: WeatherReport]
    public var states: [UUID: WeatherFetchState]
    public var providerName: String
    public init(reports: [UUID: WeatherReport], states: [UUID: WeatherFetchState], providerName: String) {
        self.reports = reports; self.states = states; self.providerName = providerName
    }
}
