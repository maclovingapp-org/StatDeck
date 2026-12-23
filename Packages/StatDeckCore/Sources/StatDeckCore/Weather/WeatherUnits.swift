import Foundation

/// Conversions from the metric values stored in weather models to display units.
public enum WeatherUnits {
    public static func fahrenheit(fromCelsius celsius: Double) -> Double { celsius * 9 / 5 + 32 }
    public static func mph(fromKmh kmh: Double) -> Double { kmh / 1.609344 }
    public static func metersPerSecond(fromKmh kmh: Double) -> Double { kmh / 3.6 }
    public static func inches(fromMillimeters millimeters: Double) -> Double { millimeters / 25.4 }
    public static func inHg(fromHectopascals hectopascals: Double) -> Double { hectopascals * 0.029529983071445 }
    public static func miles(fromMeters meters: Double) -> Double { meters / 1609.344 }

    private static let compassPoints = [
        "N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW",
    ]

    /// 16-point compass abbreviation for a meteorological direction in degrees (any range; 0/360 = "N").
    /// Returns an empty string for non-finite input.
    public static func compassPoint(degrees: Double) -> String {
        guard degrees.isFinite else { return "" }
        var normalized = degrees.truncatingRemainder(dividingBy: 360)
        if normalized < 0 { normalized += 360 }
        let index = Int((normalized / 22.5).rounded()) % compassPoints.count
        return compassPoints[index]
    }
}
