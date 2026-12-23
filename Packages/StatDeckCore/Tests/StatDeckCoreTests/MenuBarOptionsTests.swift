import Foundation
import Testing
@testable import StatDeckCore

@Suite("Menu-bar display options")
struct MenuBarOptionsTests {
    @Test func displaysSavedBeforeCPUBarsOptionDecodeAsClusters() throws {
        let json = #"{"mode":"bar","showLabel":false,"width":"standard","decimals":0,"graphScale":"automatic"}"#
        let display = try JSONDecoder().decode(StatusDisplay.self, from: Data(json.utf8))
        #expect(display.mode == .bar)
        #expect(display.cpuBars == nil)
        #expect((display.cpuBars ?? .clusters) == .clusters)
    }

    @Test func cpuBarsRoundTrip() throws {
        let display = StatusDisplay(mode: .bar, cpuBars: .cores)
        let decoded = try JSONDecoder().decode(StatusDisplay.self, from: JSONEncoder().encode(display))
        #expect(decoded.cpuBars == .cores)
    }

    @Test func timeItemsSavedBeforeContentOptionKeepShowingBoth() throws {
        var config = InstrumentConfig(kind: .time, isEnabled: true, display: StatusDisplay(mode: .text))
        #expect(config.timeContent == nil)
        #expect(config.calendarStyle == nil)
        config.timeContent = .calendar
        config.calendarStyle = .icon
        let decoded = try JSONDecoder().decode(InstrumentConfig.self, from: JSONEncoder().encode(config))
        #expect(decoded.timeContent == .calendar)
        #expect(decoded.calendarStyle == .icon)
    }

    @Test func timeContentFlags() {
        #expect(TimeContent.time.showsTime && !TimeContent.time.showsCalendar)
        #expect(!TimeContent.calendar.showsTime && TimeContent.calendar.showsCalendar)
        #expect(TimeContent.both.showsTime && TimeContent.both.showsCalendar)
    }
}

@Suite("Moon phase without a location")
struct MoonPhaseTests {
    @Test func matchesTheLocatedCalculation() {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let free = Astronomy.moonPhase(at: date)
        let located = Astronomy.moonInfo(on: date, latitude: 51.5, longitude: -0.12, timeZone: TimeZone(identifier: "Europe/London")!)
        #expect(abs(free.phase - located.phase) < 1e-9)
        #expect(abs(free.illumination - located.illumination) < 1e-9)
        #expect(free.name == located.phaseName)
    }

    @Test func knownFullMoon() {
        // Full moon of 2024-09-18 02:34 UTC (also a partial lunar eclipse).
        let full = Astronomy.moonPhase(at: Date(timeIntervalSince1970: 1_726_626_840))
        #expect(full.name == .fullMoon)
        #expect(full.illumination > 0.99)
    }
}
