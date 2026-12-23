import Foundation
import Testing
@testable import StatDeckCore

/// Numbers are formatted with the current locale, so expectations are built with the same
/// `Double.formatted` style; units and scaling decisions are asserted exactly.
@Suite("DeckFormat")
struct FormattingTests {
    private func n(_ value: Double, _ decimals: Int) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)).grouping(.automatic))
    }

    // MARK: Network rates

    @Test func bytesPerSecondScaling() {
        #expect(DeckFormat.rateParts(0) == FormattedValue(number: n(0, 0), unit: "B/s"))
        #expect(DeckFormat.rateParts(999) == FormattedValue(number: n(999, 0), unit: "B/s"))
        #expect(DeckFormat.rateParts(1_000) == FormattedValue(number: n(1, 1), unit: "KB/s"))
        #expect(DeckFormat.rateParts(1_500_000) == FormattedValue(number: n(1.5, 1), unit: "MB/s"))
        #expect(DeckFormat.rateParts(2_500_000_000) == FormattedValue(number: n(2.5, 1), unit: "GB/s"))
    }

    /// Values that would round up to "1000" in the smaller unit move to the next unit.
    @Test func autoScalingBoundaries() {
        #expect(DeckFormat.rateParts(999.4).unit == "B/s")
        #expect(DeckFormat.rateParts(999.5) == FormattedValue(number: n(0.9995, 1), unit: "KB/s"))
        #expect(DeckFormat.rateParts(999_400) == FormattedValue(number: n(999.4, 0), unit: "KB/s"))
        #expect(DeckFormat.rateParts(999_950) == FormattedValue(number: n(0.99995, 1), unit: "MB/s"))
        #expect(DeckFormat.rateParts(999_950).number == n(1, 1))
    }

    @Test func threeDigitValuesDropDecimals() {
        #expect(DeckFormat.rateParts(150_000) == FormattedValue(number: n(150, 0), unit: "KB/s"))
        #expect(DeckFormat.rateParts(99_000) == FormattedValue(number: n(99, 1), unit: "KB/s"))
    }

    @Test func bitsMultiplyByEight() {
        #expect(DeckFormat.rateParts(100, unit: .bits) == FormattedValue(number: n(800, 0), unit: "b/s"))
        #expect(DeckFormat.rateParts(1_000, unit: .bits) == FormattedValue(number: n(8, 1), unit: "kb/s"))
        #expect(DeckFormat.rateParts(12_500_000, unit: .bits) == FormattedValue(number: n(100, 0), unit: "Mb/s"))
    }

    @Test func binaryStandardUsesIECUnits() {
        #expect(DeckFormat.rateParts(1_024, standard: .binary) == FormattedValue(number: n(1, 1), unit: "KiB/s"))
        #expect(DeckFormat.rateParts(1_000, standard: .binary).unit == "B/s")
        #expect(DeckFormat.rateParts(1_048_576, standard: .binary).unit == "MiB/s")
        #expect(DeckFormat.rateParts(1_024, unit: .bits, standard: .binary).unit == "Kib/s")
    }

    @Test func decimalsAreConfigurableAndClamped() {
        #expect(DeckFormat.rateParts(1_234, decimals: 2).number == n(1.234, 2))
        #expect(DeckFormat.rateParts(1_234, decimals: 0).number == n(1.234, 0))
        #expect(DeckFormat.rateParts(1_234, decimals: 9).number == n(1.234, 3))
        #expect(DeckFormat.rateParts(1_234, decimals: -2).number == n(1.234, 0))
    }

    @Test func ratesCapAtTheLargestUnitAndNeverGoNegative() {
        #expect(DeckFormat.rateParts(5e15).unit == "TB/s")
        #expect(DeckFormat.rateParts(5e15).number == n(5_000, 0))
        #expect(DeckFormat.rateParts(-500) == FormattedValue(number: n(0, 0), unit: "B/s"))
        #expect(DeckFormat.rateParts(.nan) == FormattedValue(number: "–", unit: ""))
        #expect(DeckFormat.rateParts(.infinity).number == "–")
        #expect(DeckFormat.rate(1_500) == "\(n(1.5, 1)) KB/s")
    }

    // MARK: Bytes

    @Test func byteSizes() {
        #expect(DeckFormat.bytesParts(0) == FormattedValue(number: n(0, 0), unit: "B"))
        #expect(DeckFormat.bytesParts(512) == FormattedValue(number: n(512, 0), unit: "B"))
        #expect(DeckFormat.bytesParts(1_500) == FormattedValue(number: n(1.5, 1), unit: "KB"))
        #expect(DeckFormat.bytesParts(494_384_795_648) == FormattedValue(number: n(494.384795648, 0), unit: "GB"))
        #expect(DeckFormat.bytesParts(1_536, standard: .binary) == FormattedValue(number: n(1.5, 1), unit: "KiB"))
        #expect(DeckFormat.bytesParts(999_999) == FormattedValue(number: n(0.999999, 1), unit: "MB"))
        #expect(DeckFormat.bytesParts(3e18).unit == "PB")
        #expect(DeckFormat.bytes(UInt64(2_000_000_000)) == "\(n(2, 1)) GB")
    }

    @Test func negativeBytesKeepTheirSign() {
        #expect(DeckFormat.bytesParts(-1_500) == FormattedValue(number: "-" + n(1.5, 1), unit: "KB"))
        #expect(DeckFormat.bytesParts(.nan) == FormattedValue(number: "–", unit: ""))
    }

    // MARK: Percent, temperature, misc

    @Test func percentages() {
        #expect(DeckFormat.percent(0.5) == n(50, 0) + "%")
        #expect(DeckFormat.percent(0.1234, decimals: 1) == n(12.34, 1) + "%")
        #expect(DeckFormat.percent(1) == n(100, 0) + "%")
        #expect(DeckFormat.percent(.nan) == "–")
        #expect(DeckFormat.percentParts(.infinity) == FormattedValue(number: "–", unit: "%"))
        #expect(DeckFormat.percentParts(0.25).compact == n(25, 0) + "%")
        #expect(DeckFormat.percentParts(0.25).text == n(25, 0) + " %")
    }

    @Test func temperatures() {
        #expect(DeckFormat.temperatureValue(100, unit: .fahrenheit) == 212)
        #expect(DeckFormat.temperatureValue(-40, unit: .fahrenheit) == -40)
        #expect(DeckFormat.temperatureValue(37, unit: .celsius) == 37)
        #expect(DeckFormat.temperature(0, unit: .fahrenheit) == n(32, 0) + "°")
        #expect(DeckFormat.temperature(21.5, unit: .celsius, decimals: 1, showUnitLetter: true) == n(21.5, 1) + "°C")
        #expect(DeckFormat.temperature(100, unit: .fahrenheit, showUnitLetter: true) == n(212, 0) + "°F")
        #expect(DeckFormat.temperature(.nan, unit: .celsius) == "–°")
        #expect(TemperatureUnit.celsius.symbol == "°C" && TemperatureUnit.fahrenheit.symbol == "°F")
    }

    @Test func otherPhysicalUnits() {
        #expect(DeckFormat.frequency(megahertz: 3_228) == "\(n(3.228, 2)) GHz")
        #expect(DeckFormat.frequency(megahertz: 912) == "\(n(912, 0)) MHz")
        #expect(DeckFormat.watts(0.25) == "\(n(250, 0)) mW")
        #expect(DeckFormat.watts(12.34) == "\(n(12.34, 1)) W")
        #expect(DeckFormat.rpm(2_345) == "\(n(2_345, 0)) rpm")
        #expect(DeckFormat.milliseconds(4.25) == "\(n(4.25, 1)) ms")
        #expect(DeckFormat.milliseconds(42.5) == "\(n(42.5, 0)) ms")
        #expect(DeckFormat.volts(12.3456) == "\(n(12.3456, 2)) V")
        #expect(DeckFormat.amps(-1.5) == "\(n(-1.5, 2)) A")
        #expect(DeckFormat.watts(.nan) == "–" && DeckFormat.rpm(.infinity) == "–" && DeckFormat.frequency(megahertz: .nan) == "–")
    }

    // MARK: Durations

    private func reference(_ components: DateComponents, units: NSCalendar.Unit, count: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = count
        formatter.allowedUnits = units
        formatter.zeroFormattingBehavior = .dropLeading
        return formatter.string(from: components) ?? "–"
    }

    @Test func durationSplitsIntoDaysHoursMinutes() {
        let seconds: TimeInterval = 3 * 86_400 + 4 * 3_600 + 5 * 60 + 6
        #expect(DeckFormat.duration(seconds) ==
                reference(DateComponents(day: 3, hour: 4, minute: 5, second: 0), units: [.day, .hour, .minute], count: 2))
        #expect(DeckFormat.duration(seconds, includeSeconds: true) ==
                reference(DateComponents(day: 3, hour: 4, minute: 5, second: 6), units: [.day, .hour, .minute, .second], count: 3))
        if Locale.current.language.languageCode == .english {
            #expect(DeckFormat.duration(seconds) == "3d 4h")
            #expect(DeckFormat.duration(12 * 60) == "12m")
        }
    }

    @Test func invalidDurationsShowADash() {
        #expect(DeckFormat.duration(-1) == "–")
        #expect(DeckFormat.duration(.nan) == "–")
        #expect(DeckFormat.duration(.infinity) == "–")
    }

    // MARK: Layout samples

    @Test func widestSamplesReserveStableWidths() {
        var prefs = UnitPreferences(temperature: .celsius)
        #expect(DeckFormat.widestSample(for: .percent, preferences: prefs) == "100%")
        #expect(DeckFormat.widestSample(for: .rate, preferences: prefs) == "888.8 MB/s")
        #expect(DeckFormat.widestSample(for: .temperature, preferences: prefs) == "188°")
        prefs.percentDecimals = 1
        prefs.networkRate = .bits
        prefs.rateDecimals = 0
        prefs.temperature = .fahrenheit
        #expect(DeckFormat.widestSample(for: .percent, preferences: prefs) == "100.0%")
        #expect(DeckFormat.widestSample(for: .rate, preferences: prefs) == "888 Mb/s")
        #expect(DeckFormat.widestSample(for: .temperature, preferences: prefs) == "388°")
        prefs.networkRate = .bytes
        prefs.networkStandard = .binary
        #expect(DeckFormat.widestSample(for: .rate, preferences: prefs) == "888 MiB/s")
    }

    @Test func unitPreferenceDefaults() {
        let prefs = UnitPreferences()
        #expect(prefs.temperature == .celsius && prefs.storage == .decimal && prefs.networkRate == .bytes)
        #expect(prefs.rateDecimals == 1 && prefs.percentDecimals == 0)
        #expect(StorageStandard.decimal.base == 1_000 && StorageStandard.binary.base == 1_024)
    }
}
