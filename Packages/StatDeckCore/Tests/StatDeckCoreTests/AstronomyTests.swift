import Foundation
import Testing
@testable import StatDeckCore

@Suite("Astronomy")
struct AstronomyTests {
    // MARK: Fixtures

    struct Place {
        var latitude: Double
        var longitude: Double
        var timeZone: TimeZone
    }

    static let london = Place(latitude: 51.5074, longitude: -0.1278, timeZone: TimeZone(identifier: "Europe/London")!)
    static let newYork = Place(latitude: 40.7128, longitude: -74.0060, timeZone: TimeZone(identifier: "America/New_York")!)
    static let sydney = Place(latitude: -33.8688, longitude: 151.2093, timeZone: TimeZone(identifier: "Australia/Sydney")!)
    static let tromso = Place(latitude: 69.6492, longitude: 18.9553, timeZone: TimeZone(identifier: "Europe/Oslo")!)

    static let minute: TimeInterval = 60
    static let hour: TimeInterval = 3600

    static func date(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0,
        in timeZone: TimeZone = TimeZone(identifier: "UTC")!
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static func expectNear(
        _ actual: Date?, _ expected: Date, within tolerance: TimeInterval,
        _ label: String, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let actual else {
            Issue.record("\(label) is nil", sourceLocation: sourceLocation)
            return
        }
        let delta = actual.timeIntervalSince(expected)
        #expect(abs(delta) <= tolerance, "\(label) off by \(Int(delta)) s (got \(actual), expected \(expected))",
                sourceLocation: sourceLocation)
    }

    static func sunTimes(_ place: Place, _ y: Int, _ m: Int, _ d: Int) -> SunTimes {
        Astronomy.sunTimes(on: date(y, m, d, 12, 0, in: place.timeZone),
                           latitude: place.latitude, longitude: place.longitude, timeZone: place.timeZone)
    }

    // MARK: Ephemeris against Meeus worked examples

    @Test func meeusExample47aMoonPosition() {
        // 1992 April 12, 0h TD → JD 2448724.5
        let T = (2_448_724.5 - 2_451_545) / 36_525
        let n = Ephemeris.nutation(T: T)
        let moon = Ephemeris.moon(T: T, nutation: n)
        #expect(abs(moon.geometricLongitude - 133.162655) < 0.001)
        #expect(abs(moon.latitude - -3.229126) < 0.01)
        #expect(abs(moon.distanceKm - 368_409.7) < 10)
        #expect(abs(moon.longitude - 133.167265) < 0.002)
    }

    @Test func meeusExample25aSunPosition() {
        // 1992 October 13, 0h TD → JD 2448908.5
        let T = (2_448_908.5 - 2_451_545) / 36_525
        let n = Ephemeris.nutation(T: T)
        let sun = Ephemeris.sun(T: T, nutation: n)
        #expect(abs(sun.longitude - 199.90895) < 0.002)
        #expect(abs(sun.distanceAU - 0.99766) < 0.0001)
        let eq = Ephemeris.equatorial(longitude: sun.longitude, latitude: 0, obliquity: n.epsilon)
        #expect(abs(eq.rightAscension - 198.38083) < 0.003)
        #expect(abs(eq.declination - -7.78507) < 0.003)
    }

    // MARK: Sun times

    @Test func londonMidsummer() {
        let tz = Self.london.timeZone
        let times = Self.sunTimes(Self.london, 2024, 6, 21)
        Self.expectNear(times.sunrise, Self.date(2024, 6, 21, 4, 43, in: tz), within: 2 * Self.minute, "sunrise")
        Self.expectNear(times.sunset, Self.date(2024, 6, 21, 21, 21, in: tz), within: 2 * Self.minute, "sunset")
        Self.expectNear(times.solarNoon, Self.date(2024, 6, 21, 13, 2, in: tz), within: 2 * Self.minute, "solar noon")
        // Civil 03:57 / 22:07 (published tables). Nautical from the closed-form hour-angle
        // formula (δ = 23.44°): 02:41 / 23:23. Astronomical twilight lasts all night.
        Self.expectNear(times.civilDawn, Self.date(2024, 6, 21, 3, 57, in: tz), within: 3 * Self.minute, "civil dawn")
        Self.expectNear(times.civilDusk, Self.date(2024, 6, 21, 22, 7, in: tz), within: 3 * Self.minute, "civil dusk")
        Self.expectNear(times.nauticalDawn, Self.date(2024, 6, 21, 2, 41, in: tz), within: 3 * Self.minute, "nautical dawn")
        Self.expectNear(times.nauticalDusk, Self.date(2024, 6, 21, 23, 23, in: tz), within: 3 * Self.minute, "nautical dusk")
        #expect(times.astronomicalDawn == nil)
        #expect(times.astronomicalDusk == nil)
        #expect(!times.isPolarDay && !times.isPolarNight)
        let expectedLength = 16 * Self.hour + 38 * Self.minute
        #expect(abs((times.dayLength ?? 0) - expectedLength) < 3 * Self.minute)

        // Golden/blue hours are ordered around sunrise/sunset.
        let gm = try! #require(times.goldenHourMorning)
        let ge = try! #require(times.goldenHourEvening)
        let bm = try! #require(times.blueHourMorning)
        let be = try! #require(times.blueHourEvening)
        #expect(bm.end == gm.start)
        #expect(ge.end == be.start)
        #expect(gm.start < times.sunrise! && times.sunrise! < gm.end)
        #expect(ge.start < times.sunset! && times.sunset! < ge.end)
        #expect(times.civilDawn! == bm.start)
        #expect(times.civilDusk! == be.end)
    }

    @Test func newYorkWinterSolstice() {
        let tz = Self.newYork.timeZone
        let times = Self.sunTimes(Self.newYork, 2024, 12, 21)
        Self.expectNear(times.sunrise, Self.date(2024, 12, 21, 7, 16, in: tz), within: 2 * Self.minute, "sunrise")
        Self.expectNear(times.sunset, Self.date(2024, 12, 21, 16, 32, in: tz), within: 2 * Self.minute, "sunset")
        Self.expectNear(times.solarNoon, Self.date(2024, 12, 21, 11, 54, in: tz), within: 2 * Self.minute, "solar noon")
        // timeanddate: astronomical 05:40 / 18:08
        Self.expectNear(times.astronomicalDawn, Self.date(2024, 12, 21, 5, 40, in: tz), within: 3 * Self.minute, "astro dawn")
        Self.expectNear(times.astronomicalDusk, Self.date(2024, 12, 21, 18, 8, in: tz), within: 3 * Self.minute, "astro dusk")
    }

    @Test func sydneyNewYearsDay() {
        let tz = Self.sydney.timeZone
        let times = Self.sunTimes(Self.sydney, 2024, 1, 1)
        Self.expectNear(times.sunrise, Self.date(2024, 1, 1, 5, 47, in: tz), within: 2 * Self.minute, "sunrise")
        Self.expectNear(times.sunset, Self.date(2024, 1, 1, 20, 9, in: tz), within: 2 * Self.minute, "sunset")
        // Southern hemisphere: sun is due north at solar noon.
        let noonPosition = Astronomy.sunPosition(at: times.solarNoon!, latitude: Self.sydney.latitude,
                                                 longitude: Self.sydney.longitude)
        #expect(abs(noonPosition.azimuth - 0) < 1 || abs(noonPosition.azimuth - 360) < 1)
    }

    @Test func tromsoPolarDayAndNight() {
        let summer = Self.sunTimes(Self.tromso, 2024, 6, 21)
        #expect(summer.isPolarDay)
        #expect(!summer.isPolarNight)
        #expect(summer.sunrise == nil && summer.sunset == nil)
        #expect(summer.civilDawn == nil && summer.civilDusk == nil)
        #expect(summer.solarNoon != nil)
        #expect(abs((summer.dayLength ?? 0) - 86_400) < 1)

        let winter = Self.sunTimes(Self.tromso, 2024, 12, 21)
        #expect(winter.isPolarNight)
        #expect(!winter.isPolarDay)
        #expect(winter.sunrise == nil && winter.sunset == nil)
        #expect(winter.dayLength == 0)
        // Sun still climbs to about -3°, so civil twilight and blue hour exist, and
        // the golden-hour band is entered but its +6° upper bound never reached.
        #expect(winter.civilDawn != nil && winter.civilDusk != nil)
        #expect(winter.blueHourMorning != nil && winter.blueHourEvening != nil)
        let gm = try! #require(winter.goldenHourMorning)
        #expect(gm.end == winter.solarNoon)
    }

    @Test func dstTransitionDayIsSensible() throws {
        let tz = Self.newYork.timeZone
        let day = Self.date(2024, 3, 10, 12, 0, in: tz)
        let (start, end) = Astronomy.localDay(containing: day, timeZone: tz)
        #expect(end - start == 23 * Self.hour)

        let times = Self.sunTimes(Self.newYork, 2024, 3, 10)
        // Clocks sprang forward at 02:00. Closed-form check (δ ≈ -4.0°, EoT ≈ -10.5 min,
        // solar noon 13:06.5 EDT, semi-arc 5 h 50.6 min): sunrise 07:16, sunset 18:57 EDT.
        Self.expectNear(times.sunrise, Self.date(2024, 3, 10, 7, 16, in: tz), within: 2 * Self.minute, "sunrise")
        Self.expectNear(times.sunset, Self.date(2024, 3, 10, 18, 57, in: tz), within: 2 * Self.minute, "sunset")
        let length = try #require(times.dayLength)
        #expect(abs(length - (times.sunset!.timeIntervalSince(times.sunrise!))) < 1)

        let curve = Astronomy.altitudeCurve(on: day, latitude: Self.newYork.latitude,
                                            longitude: Self.newYork.longitude, timeZone: tz)
        #expect(curve.count == 23 * 6 + 1)

        let fallBack = Astronomy.altitudeCurve(on: Self.date(2024, 11, 3, 12, 0, in: tz), latitude: Self.newYork.latitude,
                                               longitude: Self.newYork.longitude, timeZone: tz)
        #expect(fallBack.count == 25 * 6 + 1)
    }

    @Test func sunAltitudeAtComputedEventsMatchesThresholds() {
        let cases: [(Place, Int, Int, Int)] = [
            (Self.london, 2024, 6, 21), (Self.newYork, 2024, 12, 21), (Self.sydney, 2024, 1, 1),
            (Self.london, 2025, 3, 20), (Self.tromso, 2024, 3, 1),
        ]
        for (place, y, m, d) in cases {
            let times = Self.sunTimes(place, y, m, d)
            let checks: [(Date?, Double)] = [
                (times.sunrise, -0.833), (times.sunset, -0.833),
                (times.civilDawn, -6), (times.civilDusk, -6),
                (times.nauticalDawn, -12), (times.nauticalDusk, -12),
                (times.astronomicalDawn, -18), (times.astronomicalDusk, -18),
            ]
            for (event, threshold) in checks {
                guard let event else { continue }
                let alt = Astronomy.sunPosition(at: event, latitude: place.latitude, longitude: place.longitude).altitude
                #expect(abs(alt - threshold) < 0.05, "altitude \(alt) at event for threshold \(threshold)")
            }
            #expect(times.sunrise != nil && times.sunset != nil)
        }
    }

    @Test func solarNoonIsDueSouthAndHighest() throws {
        let times = Self.sunTimes(Self.london, 2024, 6, 21)
        let noon = try #require(times.solarNoon)
        let p = Astronomy.sunPosition(at: noon, latitude: Self.london.latitude, longitude: Self.london.longitude)
        #expect(abs(p.azimuth - 180) < 0.1)
        // 90 - 51.5074 + 23.44 ≈ 61.93
        #expect(abs(p.altitude - 61.93) < 0.05)
        let before = Astronomy.sunPosition(at: noon.addingTimeInterval(-600), latitude: Self.london.latitude,
                                           longitude: Self.london.longitude)
        #expect(before.altitude < p.altitude)
        #expect(before.azimuth < 180)
    }

    // MARK: Moon

    @Test func nextPrincipalPhasesApril2024() {
        let info = Astronomy.moonInfo(on: Self.date(2024, 4, 1, 0, 0), latitude: Self.london.latitude,
                                      longitude: Self.london.longitude, timeZone: Self.london.timeZone)
        // Full moon 2024-04-23 23:49 UTC, new moon (total eclipse) 2024-04-08 18:21 UTC.
        Self.expectNear(info.nextFullMoon, Self.date(2024, 4, 23, 23, 49), within: Self.hour, "full moon")
        Self.expectNear(info.nextNewMoon, Self.date(2024, 4, 8, 18, 21), within: Self.hour, "new moon")
        // Actually far tighter than the ±1 h requirement.
        Self.expectNear(info.nextFullMoon, Self.date(2024, 4, 23, 23, 49), within: 5 * Self.minute, "full moon (tight)")
        Self.expectNear(info.nextNewMoon, Self.date(2024, 4, 8, 18, 21), within: 5 * Self.minute, "new moon (tight)")
        // Last quarter is 2024-04-02 03:15 UTC (~27 h later) → phase ≈ 0.712, just outside
        // the ±0.0339 quarter window.
        #expect(info.phaseName == .waningGibbous)
        #expect(abs(info.phase - 0.712) < 0.005)
        // Previous new moon 2024-03-10 09:00 UTC → age ≈ 21.6 d.
        #expect(abs(info.ageDays - 21.625) < 0.1)
    }

    @Test(arguments: [
        // (search start, expected event, isFull) — published USNO times, UTC.
        (date(2024, 1, 5, 0, 0), date(2024, 1, 11, 11, 57), false),
        (date(2024, 1, 12, 0, 0), date(2024, 1, 25, 17, 54), true),
        (date(2024, 6, 10, 0, 0), date(2024, 6, 22, 1, 8), true),
        (date(2024, 12, 20, 0, 0), date(2024, 12, 30, 22, 27), false),
        (date(2025, 1, 1, 0, 0), date(2025, 1, 13, 22, 27), true),
    ])
    func principalPhaseTimes(start: Date, expected: Date, isFull: Bool) {
        let info = Astronomy.moonInfo(on: start, latitude: 0, longitude: 0, timeZone: TimeZone(identifier: "UTC")!)
        Self.expectNear(isFull ? info.nextFullMoon : info.nextNewMoon, expected, within: 5 * Self.minute,
                        isFull ? "full moon" : "new moon")
    }

    @Test func illuminationAtFullAndNewMoon() {
        let full = Astronomy.moonInfo(on: Self.date(2024, 4, 23, 23, 49), latitude: 0, longitude: 0,
                                      timeZone: TimeZone(identifier: "UTC")!)
        #expect(full.illumination > 0.98)
        #expect(full.phaseName == .fullMoon)
        #expect(abs(full.phase - 0.5) < 0.002)

        let fullDay = Astronomy.moonInfo(on: Self.date(2024, 4, 23, 12, 0), latitude: 0, longitude: 0,
                                         timeZone: TimeZone(identifier: "UTC")!)
        #expect(fullDay.illumination > 0.98)

        let new = Astronomy.moonInfo(on: Self.date(2024, 4, 8, 18, 21), latitude: 0, longitude: 0,
                                     timeZone: TimeZone(identifier: "UTC")!)
        #expect(new.illumination < 0.02)
        #expect(new.phaseName == .newMoon)
        // The previous lunation (from 2024-03-10 09:00 UTC) lasted 29.39 d.
        #expect(new.ageDays < 0.05 || new.ageDays > 29.3)

        // Right after the new moon the next new moon is a full lunation away.
        let after = Astronomy.moonInfo(on: Self.date(2024, 4, 8, 20, 0), latitude: 0, longitude: 0,
                                       timeZone: TimeZone(identifier: "UTC")!)
        Self.expectNear(after.nextNewMoon, Self.date(2024, 5, 8, 3, 22), within: Self.hour, "May new moon")
        #expect(after.ageDays > 0 && after.ageDays < 0.1)
    }

    @Test func moonriseAndMoonsetMatchHorizonThreshold() {
        let cases: [(Place, Date)] = [
            (Self.london, Self.date(2024, 4, 15, 12, 0, in: Self.london.timeZone)),
            (Self.newYork, Self.date(2024, 4, 23, 12, 0, in: Self.newYork.timeZone)),
            (Self.sydney, Self.date(2024, 1, 20, 12, 0, in: Self.sydney.timeZone)),
            (Self.london, Self.date(2025, 9, 7, 12, 0, in: Self.london.timeZone)),
        ]
        var eventCount = 0
        for (place, day) in cases {
            let info = Astronomy.moonInfo(on: day, latitude: place.latitude, longitude: place.longitude,
                                          timeZone: place.timeZone)
            let (start, end) = Astronomy.localDay(containing: day, timeZone: place.timeZone)
            for event in [info.moonrise, info.moonset].compactMap({ $0 }) {
                eventCount += 1
                #expect(event.timeIntervalSince1970 >= start && event.timeIntervalSince1970 < end)
                let alt = Astronomy.moonPosition(at: event, latitude: place.latitude, longitude: place.longitude).altitude
                let threshold = Astronomy.moonRiseSetAltitude(at: event, latitude: place.latitude,
                                                              longitude: place.longitude)
                #expect(abs(alt - threshold) < 0.1, "moon altitude \(alt) vs threshold \(threshold)")
                // Threshold ≈ -(34' + ~15.5') for the topocentric centre.
                #expect(threshold < -0.8 && threshold > -0.87)
            }
            if let rise = info.moonrise {
                let a = Astronomy.moonPosition(at: rise.addingTimeInterval(-300), latitude: place.latitude,
                                               longitude: place.longitude).altitude
                let b = Astronomy.moonPosition(at: rise.addingTimeInterval(300), latitude: place.latitude,
                                               longitude: place.longitude).altitude
                #expect(a < b, "moon must be climbing at moonrise")
            }
        }
        #expect(eventCount >= 6)
    }

    @Test func moonNearSunOnEclipseDay() throws {
        // On the 2024-04-08 eclipse day the Moon rises and sets within ~1.5 h of the Sun.
        let tz = Self.newYork.timeZone
        let day = Self.date(2024, 4, 8, 12, 0, in: tz)
        let sun = Astronomy.sunTimes(on: day, latitude: Self.newYork.latitude, longitude: Self.newYork.longitude, timeZone: tz)
        let moon = Astronomy.moonInfo(on: day, latitude: Self.newYork.latitude, longitude: Self.newYork.longitude, timeZone: tz)
        let moonrise = try #require(moon.moonrise)
        let moonset = try #require(moon.moonset)
        #expect(abs(moonrise.timeIntervalSince(sun.sunrise!)) < 1.5 * Self.hour)
        #expect(abs(moonset.timeIntervalSince(sun.sunset!)) < 1.5 * Self.hour)
    }

    @Test func phaseNameBoundaries() {
        #expect(MoonPhaseName(phase: 0) == .newMoon)
        #expect(MoonPhaseName(phase: 0.03) == .newMoon)
        #expect(MoonPhaseName(phase: 0.97) == .newMoon)
        #expect(MoonPhaseName(phase: 0.1) == .waxingCrescent)
        #expect(MoonPhaseName(phase: 0.25) == .firstQuarter)
        #expect(MoonPhaseName(phase: 0.4) == .waxingGibbous)
        #expect(MoonPhaseName(phase: 0.5) == .fullMoon)
        #expect(MoonPhaseName(phase: 0.6) == .waningGibbous)
        #expect(MoonPhaseName(phase: 0.75) == .lastQuarter)
        #expect(MoonPhaseName(phase: 0.9) == .waningCrescent)
        for name in MoonPhaseName.allCases {
            #expect(name.symbolName.hasPrefix("moonphase."))
            #expect(!name.displayName.isEmpty)
        }
    }

    // MARK: Altitude curve

    @Test func altitudeCurveCoversWholeLocalDay() {
        let tz = Self.london.timeZone
        let day = Self.date(2024, 6, 21, 15, 0, in: tz)
        let curve = Astronomy.altitudeCurve(on: day, latitude: Self.london.latitude,
                                            longitude: Self.london.longitude, timeZone: tz)
        #expect(curve.count == 145)
        #expect(curve.first?.date == Self.date(2024, 6, 21, 0, 0, in: tz))
        #expect(curve.last?.date == Self.date(2024, 6, 22, 0, 0, in: tz))
        for (a, b) in zip(curve, curve.dropFirst()) {
            #expect(b.date.timeIntervalSince(a.date) == 600)
        }
        let maxSun = curve.map(\.sun).max()!
        #expect(abs(maxSun - 61.93) < 0.2)
        #expect(curve.allSatisfy { (-90...90).contains($0.sun) && (-90...90).contains($0.moon) })

        let coarse = Astronomy.altitudeCurve(on: day, latitude: Self.london.latitude,
                                             longitude: Self.london.longitude, timeZone: tz, step: 3600)
        #expect(coarse.count == 25)
    }

    @Test func altitudeCurveIsFast() {
        let tz = Self.london.timeZone
        let day = Self.date(2024, 6, 21, 15, 0, in: tz)
        // Warm up.
        _ = Astronomy.altitudeCurve(on: day, latitude: 51.5, longitude: -0.12, timeZone: tz)
        let clock = ContinuousClock()
        let runs = 20
        let elapsed = clock.measure {
            for _ in 0..<runs {
                _ = Astronomy.altitudeCurve(on: day, latitude: 51.5, longitude: -0.12, timeZone: tz)
            }
        }
        let perCall = elapsed / runs
        // ~0.1 ms optimised, ~1 ms in an unoptimised debug build.
        #expect(perCall < .milliseconds(5), "altitudeCurve took \(perCall)")
    }
}
