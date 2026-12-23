import Foundation

/// The eight conventional named lunar phases.
public enum MoonPhaseName: String, Sendable, Codable, CaseIterable {
    case newMoon
    case waxingCrescent
    case firstQuarter
    case waxingGibbous
    case fullMoon
    case waningGibbous
    case lastQuarter
    case waningCrescent

    /// Half-width (in phase fraction) of the new / quarter / full windows (~1 day).
    static let principalWindow = 0.0339

    /// Classifies a phase fraction in `[0, 1)` (0 = new, 0.5 = full).
    public init(phase: Double) {
        var p = phase.truncatingRemainder(dividingBy: 1)
        if p < 0 { p += 1 }
        let w = Self.principalWindow
        switch p {
        case ..<w: self = .newMoon
        case ..<(0.25 - w): self = .waxingCrescent
        case ...(0.25 + w): self = .firstQuarter
        case ..<(0.5 - w): self = .waxingGibbous
        case ...(0.5 + w): self = .fullMoon
        case ..<(0.75 - w): self = .waningGibbous
        case ...(0.75 + w): self = .lastQuarter
        case ...(1 - w): self = .waningCrescent
        default: self = .newMoon
        }
    }

    public var displayName: String {
        switch self {
        case .newMoon: String(localized: "New Moon")
        case .waxingCrescent: String(localized: "Waxing Crescent")
        case .firstQuarter: String(localized: "First Quarter")
        case .waxingGibbous: String(localized: "Waxing Gibbous")
        case .fullMoon: String(localized: "Full Moon")
        case .waningGibbous: String(localized: "Waning Gibbous")
        case .lastQuarter: String(localized: "Last Quarter")
        case .waningCrescent: String(localized: "Waning Crescent")
        }
    }

    /// SF Symbols name for the phase.
    public var symbolName: String {
        switch self {
        case .newMoon: "moonphase.new.moon"
        case .waxingCrescent: "moonphase.waxing.crescent"
        case .firstQuarter: "moonphase.first.quarter"
        case .waxingGibbous: "moonphase.waxing.gibbous"
        case .fullMoon: "moonphase.full.moon"
        case .waningGibbous: "moonphase.waning.gibbous"
        case .lastQuarter: "moonphase.last.quarter"
        case .waningCrescent: "moonphase.waning.crescent"
        }
    }
}

/// Solar events for one local calendar day. Any event that does not occur within the
/// day (local midnight to next local midnight) is `nil`.
public struct SunTimes: Sendable, Hashable, Codable {
    /// Upper limb crosses the horizon (true altitude of centre = -0.833°), rising.
    public var sunrise: Date?
    /// Upper limb crosses the horizon (true altitude of centre = -0.833°), setting.
    public var sunset: Date?
    /// Upper meridian transit (local hour angle = 0).
    public var solarNoon: Date?
    /// Centre at -6°.
    public var civilDawn: Date?
    public var civilDusk: Date?
    /// Centre at -12°.
    public var nauticalDawn: Date?
    public var nauticalDusk: Date?
    /// Centre at -18°.
    public var astronomicalDawn: Date?
    public var astronomicalDusk: Date?
    /// Sun between -4° and +6°.
    public var goldenHourMorning: DateInterval?
    public var goldenHourEvening: DateInterval?
    /// Sun between -6° and -4°.
    public var blueHourMorning: DateInterval?
    public var blueHourEvening: DateInterval?
    /// `sunset - sunrise` on ordinary days. On polar days it is the full length of the
    /// local day, on polar nights 0, and on irregular high-latitude days (sunset before
    /// sunrise) the total time the sun spends above the horizon within the day.
    public var dayLength: TimeInterval?
    /// The sun stays above the horizon for the whole local day.
    public var isPolarDay: Bool
    /// The sun stays below the horizon for the whole local day.
    public var isPolarNight: Bool

    public init(
        sunrise: Date? = nil, sunset: Date? = nil, solarNoon: Date? = nil,
        civilDawn: Date? = nil, civilDusk: Date? = nil,
        nauticalDawn: Date? = nil, nauticalDusk: Date? = nil,
        astronomicalDawn: Date? = nil, astronomicalDusk: Date? = nil,
        goldenHourMorning: DateInterval? = nil, goldenHourEvening: DateInterval? = nil,
        blueHourMorning: DateInterval? = nil, blueHourEvening: DateInterval? = nil,
        dayLength: TimeInterval? = nil, isPolarDay: Bool = false, isPolarNight: Bool = false
    ) {
        self.sunrise = sunrise
        self.sunset = sunset
        self.solarNoon = solarNoon
        self.civilDawn = civilDawn
        self.civilDusk = civilDusk
        self.nauticalDawn = nauticalDawn
        self.nauticalDusk = nauticalDusk
        self.astronomicalDawn = astronomicalDawn
        self.astronomicalDusk = astronomicalDusk
        self.goldenHourMorning = goldenHourMorning
        self.goldenHourEvening = goldenHourEvening
        self.blueHourMorning = blueHourMorning
        self.blueHourEvening = blueHourEvening
        self.dayLength = dayLength
        self.isPolarDay = isPolarDay
        self.isPolarNight = isPolarNight
    }
}

/// Lunar state at an instant plus rise/set for the local day containing it.
public struct MoonInfo: Sendable, Hashable, Codable {
    /// 0 = new, 0.25 first quarter, 0.5 full, 0.75 last quarter; cycles in `[0, 1)`.
    /// Derived from the Moon–Sun ecliptic longitude difference (elongation in longitude).
    public var phase: Double
    /// Illuminated fraction of the disc, 0...1 (Meeus 48.1, from the true phase angle).
    public var illumination: Double
    public var phaseName: MoonPhaseName
    /// Days elapsed since the previous (true) new moon.
    public var ageDays: Double
    /// First moonrise / moonset within the requested local day, `nil` if none.
    public var moonrise: Date?
    public var moonset: Date?
    public var nextNewMoon: Date
    public var nextFullMoon: Date

    public init(
        phase: Double, illumination: Double, phaseName: MoonPhaseName, ageDays: Double,
        moonrise: Date?, moonset: Date?, nextNewMoon: Date, nextFullMoon: Date
    ) {
        self.phase = phase
        self.illumination = illumination
        self.phaseName = phaseName
        self.ageDays = ageDays
        self.moonrise = moonrise
        self.moonset = moonset
        self.nextNewMoon = nextNewMoon
        self.nextFullMoon = nextFullMoon
    }
}

/// Horizontal coordinates in degrees. Altitude is the true (airless, unrefracted)
/// altitude of the body's centre; azimuth is measured from north, clockwise (east = 90°).
public struct HorizontalPosition: Sendable, Hashable, Codable {
    public var altitude: Double
    public var azimuth: Double

    public init(altitude: Double, azimuth: Double) {
        self.altitude = altitude
        self.azimuth = azimuth
    }
}

/// One point of a sun/moon altitude curve (degrees, same convention as `HorizontalPosition`).
public struct AltitudeSample: Sendable, Hashable, Codable {
    public var date: Date
    public var sun: Double
    public var moon: Double

    public init(date: Date, sun: Double, moon: Double) {
        self.date = date
        self.sun = sun
        self.moon = moon
    }
}
