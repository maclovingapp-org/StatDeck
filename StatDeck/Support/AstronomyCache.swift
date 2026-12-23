import Foundation
import StatDeckCore

/// Day-constant astronomy for views that redraw often (the Time page every minute, the
/// calendar agenda on hover). Sun times and the altitude curve depend only on the place and
/// the local day; the moon's phase drifts slowly, so it is kept per hour. Bounded: the
/// whole cache is dropped once it holds more than a few dozen entries.
@MainActor
enum AstronomyCache {
    private static var sun: [String: SunTimes] = [:]
    private static var curves: [String: [AltitudeSample]] = [:]
    private static var moon: [String: MoonInfo] = [:]
    private static let limit = 48

    private static func key(_ place: SavedLocation, _ date: Date, granularity: Calendar.Component) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = place.timeZone
        let start = calendar.dateInterval(of: granularity, for: date)?.start ?? date
        return "\(place.latitude),\(place.longitude),\(place.timeZone.identifier),\(start.timeIntervalSince1970)"
    }

    static func sunTimes(_ place: SavedLocation, on date: Date) -> SunTimes {
        let key = key(place, date, granularity: .day)
        if let cached = sun[key] { return cached }
        if sun.count > limit { sun.removeAll() }
        let value = Astronomy.sunTimes(on: date, latitude: place.latitude, longitude: place.longitude, timeZone: place.timeZone)
        sun[key] = value
        return value
    }

    static func altitudeCurve(_ place: SavedLocation, on date: Date) -> [AltitudeSample] {
        let key = key(place, date, granularity: .day)
        if let cached = curves[key] { return cached }
        if curves.count > limit { curves.removeAll() }
        let value = Astronomy.altitudeCurve(on: date, latitude: place.latitude, longitude: place.longitude, timeZone: place.timeZone)
        curves[key] = value
        return value
    }

    static func moonInfo(_ place: SavedLocation, at date: Date) -> MoonInfo {
        let key = key(place, date, granularity: .hour)
        if let cached = moon[key] { return cached }
        if moon.count > limit { moon.removeAll() }
        let value = Astronomy.moonInfo(on: date, latitude: place.latitude, longitude: place.longitude, timeZone: place.timeZone)
        moon[key] = value
        return value
    }
}
