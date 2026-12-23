import Foundation

/// Offline sun & moon calculator.
///
/// Conventions
/// - `latitude` in degrees north, `longitude` in degrees **east** (west is negative).
/// - Altitudes are true (airless) altitudes of the body's centre; the Moon's is topocentric
///   (parallax-corrected for an observer at sea level). Refraction is only accounted for
///   inside the rise/set thresholds, not in returned positions.
/// - Sunrise/sunset: centre at −0.833° (34′ refraction + 16′ semi-diameter).
///   Civil −6°, nautical −12°, astronomical −18°. Golden hour −4°…+6°, blue hour −6°…−4°.
/// - Moonrise/moonset: *topocentric* centre altitude = −(0.5667° + semi-diameter), i.e. the
///   upper limb on the refracted horizon. This is equivalent to Meeus' geocentric
///   h₀ = 0.7275·π − 0.5667° (≈ +0.125° for the mean parallax).
/// - A "day" is the calendar day containing the given date in `timeZone`, from local
///   midnight to the next local midnight (23 h / 25 h on DST transition days).
/// - Events are found by sampling every 10 minutes and bisecting each crossing to ~1 s,
///   so a grazing event that begins and ends between two samples (only possible within
///   a few days of polar day/night) can be missed.
public enum Astronomy {
    static let sunriseAltitude = -0.833
    static let civilAltitude = -6.0
    static let nauticalAltitude = -12.0
    static let astronomicalAltitude = -18.0
    static let blueHourUpperAltitude = -4.0
    static let goldenHourUpperAltitude = 6.0
    static let eventSampleStep: TimeInterval = 600

    // MARK: Public API

    public static func sunTimes(on day: Date, latitude: Double, longitude: Double, timeZone: TimeZone) -> SunTimes {
        let (start, end) = localDay(containing: day, timeZone: timeZone)
        let times = sampleTimes(start: start, end: end, step: eventSampleStep)
        var alts = [Double](repeating: 0, count: times.count)
        for i in times.indices {
            alts[i] = Ephemeris.sunAltitude(unix: times[i], latitude: latitude, longitude: longitude)
        }
        let altitude: (Double) -> Double = {
            Ephemeris.sunAltitude(unix: $0, latitude: latitude, longitude: longitude)
        }
        func events(_ level: Double) -> Crossings {
            findCrossings(times: times, values: alts, end: end, offset: level, function: altitude)
        }

        let horizon = events(sunriseAltitude)
        let civil = events(civilAltitude)
        let nautical = events(nauticalAltitude)
        let astronomical = events(astronomicalAltitude)
        let blueUpper = events(blueHourUpperAltitude)
        let goldenUpper = events(goldenHourUpperAltitude)

        let noon = solarNoon(start: start, end: end, latitude: latitude, longitude: longitude)
        let peak = noon.map(altitude) ?? (alts.max() ?? -90)
        let startAlt = alts.first ?? -90
        let endAlt = alts.last ?? -90

        var result = SunTimes()
        result.solarNoon = noon.map(Date.init(timeIntervalSince1970:))
        result.sunrise = horizon.firstRising.map(Date.init(timeIntervalSince1970:))
        result.sunset = horizon.lastSetting.map(Date.init(timeIntervalSince1970:))
        result.civilDawn = civil.firstRising.map(Date.init(timeIntervalSince1970:))
        result.civilDusk = civil.lastSetting.map(Date.init(timeIntervalSince1970:))
        result.nauticalDawn = nautical.firstRising.map(Date.init(timeIntervalSince1970:))
        result.nauticalDusk = nautical.lastSetting.map(Date.init(timeIntervalSince1970:))
        result.astronomicalDawn = astronomical.firstRising.map(Date.init(timeIntervalSince1970:))
        result.astronomicalDusk = astronomical.lastSetting.map(Date.init(timeIntervalSince1970:))

        let band = BandContext(
            dayStart: start, dayEnd: end, noon: noon, peak: peak, startAltitude: startAlt, endAltitude: endAlt
        )
        result.goldenHourMorning = band.morning(
            low: blueHourUpperAltitude, lowEvents: blueUpper, high: goldenHourUpperAltitude, highEvents: goldenUpper)
        result.goldenHourEvening = band.evening(
            low: blueHourUpperAltitude, lowEvents: blueUpper, high: goldenHourUpperAltitude, highEvents: goldenUpper)
        result.blueHourMorning = band.morning(
            low: civilAltitude, lowEvents: civil, high: blueHourUpperAltitude, highEvents: blueUpper)
        result.blueHourEvening = band.evening(
            low: civilAltitude, lowEvents: civil, high: blueHourUpperAltitude, highEvents: blueUpper)

        let alwaysUp = horizon.isEmpty && alts.allSatisfy { $0 >= sunriseAltitude }
        let alwaysDown = horizon.isEmpty && alts.allSatisfy { $0 < sunriseAltitude }
        result.isPolarDay = alwaysUp
        result.isPolarNight = alwaysDown
        result.dayLength = timeAbove(crossings: horizon, startsAbove: startAlt >= sunriseAltitude, start: start, end: end)
        return result
    }

    public static func sunPosition(at date: Date, latitude: Double, longitude: Double) -> HorizontalPosition {
        let s = Ephemeris.sunState(unix: date.timeIntervalSince1970, latitude: latitude, longitude: longitude)
        return HorizontalPosition(altitude: s.altitude, azimuth: s.azimuth)
    }

    public static func moonPosition(at date: Date, latitude: Double, longitude: Double) -> HorizontalPosition {
        let m = Ephemeris.moonState(unix: date.timeIntervalSince1970, latitude: latitude, longitude: longitude)
        return HorizontalPosition(altitude: m.altitude, azimuth: m.azimuth)
    }

    /// The Moon's phase and illuminated fraction at an instant. Both are the same everywhere
    /// on Earth, so no location is needed (unlike moonrise and moonset).
    public static func moonPhase(at date: Date) -> (phase: Double, illumination: Double, name: MoonPhaseName) {
        let state = Ephemeris.lunarPhase(unix: date.timeIntervalSince1970)
        var phase = state.elongationLongitude / 360
        if phase >= 1 { phase = 0 }
        return (phase, min(1, max(0, state.illumination)), MoonPhaseName(phase: phase))
    }

    /// Phase, illumination, age and next new/full moon are evaluated at the instant `day`;
    /// moonrise/moonset are the first ones within the local calendar day containing it.
    public static func moonInfo(on day: Date, latitude: Double, longitude: Double, timeZone: TimeZone) -> MoonInfo {
        let t = day.timeIntervalSince1970
        let state = Ephemeris.lunarPhase(unix: t)
        var phase = state.elongationLongitude / 360
        if phase >= 1 { phase = 0 }
        let previousNew = previousLunarPhase(before: t, targetElongation: 0)

        let (start, end) = localDay(containing: day, timeZone: timeZone)
        let times = sampleTimes(start: start, end: end, step: eventSampleStep)
        let g: (Double) -> Double = {
            let m = Ephemeris.moonState(unix: $0, latitude: latitude, longitude: longitude)
            return m.altitude - m.riseSetAltitude
        }
        var values = [Double](repeating: 0, count: times.count)
        for i in times.indices { values[i] = g(times[i]) }
        let crossings = findCrossings(times: times, values: values, end: end, offset: 0, function: g)

        return MoonInfo(
            phase: phase,
            illumination: min(1, max(0, state.illumination)),
            phaseName: MoonPhaseName(phase: phase),
            ageDays: max(0, (t - previousNew) / 86_400),
            moonrise: crossings.rising.first.map(Date.init(timeIntervalSince1970:)),
            moonset: crossings.setting.first.map(Date.init(timeIntervalSince1970:)),
            nextNewMoon: Date(timeIntervalSince1970: nextLunarPhase(after: t, targetElongation: 0)),
            nextFullMoon: Date(timeIntervalSince1970: nextLunarPhase(after: t, targetElongation: 180))
        )
    }

    /// Sun and moon altitude across the local day containing `day`, sampled every `step` seconds (default 600).
    /// The first sample is at local midnight and the last exactly at the next local midnight.
    public static func altitudeCurve(
        on day: Date, latitude: Double, longitude: Double, timeZone: TimeZone, step: TimeInterval = 600
    ) -> [AltitudeSample] {
        let (start, end) = localDay(containing: day, timeZone: timeZone)
        let safeStep = step.isFinite && step >= 1 ? step : 600
        let times = sampleTimes(start: start, end: end, step: safeStep)
        var samples: [AltitudeSample] = []
        samples.reserveCapacity(times.count)
        for t in times {
            let sun = Ephemeris.sunAltitude(unix: t, latitude: latitude, longitude: longitude)
            let moon = Ephemeris.moonState(unix: t, latitude: latitude, longitude: longitude).altitude
            samples.append(AltitudeSample(date: Date(timeIntervalSince1970: t), sun: sun, moon: moon))
        }
        return samples
    }

    // MARK: Internal helpers (visible to tests)

    /// Topocentric moon altitude at which rise/set is defined, for the given instant.
    static func moonRiseSetAltitude(at date: Date, latitude: Double, longitude: Double) -> Double {
        Ephemeris.moonState(unix: date.timeIntervalSince1970, latitude: latitude, longitude: longitude).riseSetAltitude
    }

    /// Local midnight → next local midnight, as Unix seconds.
    static func localDay(containing day: Date, timeZone: TimeZone) -> (start: Double, end: Double) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if let interval = calendar.dateInterval(of: .day, for: day) {
            return (interval.start.timeIntervalSince1970, interval.end.timeIntervalSince1970)
        }
        let start = calendar.startOfDay(for: day).timeIntervalSince1970
        return (start, start + 86_400)
    }

    static func sampleTimes(start: Double, end: Double, step: Double) -> [Double] {
        let count = Int(((end - start) / step).rounded(.up))
        var times = [Double]()
        times.reserveCapacity(count + 1)
        for i in 0..<count { times.append(start + Double(i) * step) }
        times.append(end)
        return times
    }

    struct Crossings {
        var rising: [Double] = []
        var setting: [Double] = []
        var firstRising: Double? { rising.first }
        var lastSetting: Double? { setting.last }
        var isEmpty: Bool { rising.isEmpty && setting.isEmpty }
    }

    /// Finds where `function` crosses `offset` (pre-sampled as `values` at `times`) and bisects
    /// each crossing to ~1 s. Crossings at or after `end` are dropped.
    static func findCrossings(
        times: [Double], values: [Double], end: Double, offset: Double, function: (Double) -> Double
    ) -> Crossings {
        var result = Crossings()
        guard times.count >= 2 else { return result }
        for i in 0..<(times.count - 1) {
            let a = values[i] - offset, b = values[i + 1] - offset
            let aBelow = a < 0, bBelow = b < 0
            guard aBelow != bBelow else { continue }
            var lo = times[i], hi = times[i + 1]
            // Invariant: function(lo) has the same sign as `a`.
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if (function(mid) - offset < 0) == aBelow { lo = mid } else { hi = mid }
            }
            let t = (lo + hi) / 2
            guard t < end else { continue }
            if aBelow { result.rising.append(t) } else { result.setting.append(t) }
        }
        return result
    }

    /// Upper transit (hour angle 0) within [start, end), or nil.
    static func solarNoon(start: Double, end: Double, latitude: Double, longitude: Double) -> Double? {
        func refine(_ guess: Double) -> Double {
            var t = guess
            for _ in 0..<5 {
                let h = Ephemeris.sunState(unix: t, latitude: latitude, longitude: longitude).hourAngle
                t -= h / 360 * 86_400
                if abs(h) < 1e-5 { break }
            }
            return t
        }
        let t = refine((start + end) / 2)
        if t >= start, t < end { return t }
        let shifted = refine(t < start ? t + 86_400 : t - 86_400)
        return shifted >= start && shifted < end ? shifted : nil
    }

    /// Total time above a threshold, given the ordered crossings of that threshold.
    static func timeAbove(crossings: Crossings, startsAbove: Bool, start: Double, end: Double) -> TimeInterval {
        let events = (crossings.rising.map { ($0, true) } + crossings.setting.map { ($0, false) })
            .sorted { $0.0 < $1.0 }
        var above = startsAbove
        var last = start
        var total = 0.0
        for (t, isRising) in events {
            if above && !isRising { total += t - last }
            above = isRising
            last = t
        }
        if above { total += end - last }
        return total
    }

    /// Builds morning/evening intervals for a sun-altitude band [low, high].
    struct BandContext {
        var dayStart: Double
        var dayEnd: Double
        var noon: Double?
        var peak: Double
        var startAltitude: Double
        var endAltitude: Double

        func morning(low: Double, lowEvents: Crossings, high: Double, highEvents: Crossings) -> DateInterval? {
            let inBandAtStart = startAltitude >= low && startAltitude < high
            guard let begin = lowEvents.firstRising ?? (inBandAtStart ? dayStart : nil) else { return nil }
            if let finish = highEvents.rising.first(where: { $0 > begin }) {
                return DateInterval(start: .init(timeIntervalSince1970: begin), end: .init(timeIntervalSince1970: finish))
            }
            if peak < high, peak >= low, let noon, noon > begin {
                return DateInterval(start: .init(timeIntervalSince1970: begin), end: .init(timeIntervalSince1970: noon))
            }
            return nil
        }

        func evening(low: Double, lowEvents: Crossings, high: Double, highEvents: Crossings) -> DateInterval? {
            let inBandAtEnd = endAltitude >= low && endAltitude < high
            guard let finish = lowEvents.lastSetting ?? (inBandAtEnd ? dayEnd : nil) else { return nil }
            if let begin = highEvents.setting.last(where: { $0 < finish }) {
                return DateInterval(start: .init(timeIntervalSince1970: begin), end: .init(timeIntervalSince1970: finish))
            }
            if peak < high, peak >= low, let noon, noon < finish {
                return DateInterval(start: .init(timeIntervalSince1970: noon), end: .init(timeIntervalSince1970: finish))
            }
            return nil
        }
    }

    // MARK: Lunar phase search

    /// First instant strictly after `t` when the apparent Moon−Sun longitude equals `target` (degrees).
    static func nextLunarPhase(after t: Double, targetElongation target: Double) -> Double {
        var diff = Ephemeris.normalize360(target - Ephemeris.elongation(unix: t))
        if diff < 1e-4 { diff += 360 }
        return refinePhase(guess: t + diff / Ephemeris.meanElongationRate * 86_400, target: target)
    }

    /// Last instant at or before `t` when the apparent Moon−Sun longitude equals `target` (degrees).
    static func previousLunarPhase(before t: Double, targetElongation target: Double) -> Double {
        let diff = Ephemeris.normalize360(Ephemeris.elongation(unix: t) - target)
        return refinePhase(guess: t - diff / Ephemeris.meanElongationRate * 86_400, target: target)
    }

    private static func refinePhase(guess: Double, target: Double) -> Double {
        var x = guess
        for _ in 0..<12 {
            let d = Ephemeris.normalize180(target - Ephemeris.elongation(unix: x))
            x += d / Ephemeris.meanElongationRate * 86_400
            if abs(d) < 1e-6 { break }
        }
        return x
    }
}
