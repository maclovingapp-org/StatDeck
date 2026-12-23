import Foundation

/// Low-level solar and lunar ephemeris (Meeus, *Astronomical Algorithms*, 2nd ed.).
///
/// - Sun: chapter 25 "low accuracy" theory (~0.01°), plus the chapter 22 nutation series.
/// - Moon: chapter 47 (ELP-2000/82 abridged) with every term of tables 47.A (longitude &
///   distance) and the 30 largest terms of 47.B (latitude); accuracy ~10" in longitude,
///   ~0.01° in latitude, a few km in distance.
/// - Sidereal time: equation 12.4 plus the equation of the equinoxes.
///
/// All angles are degrees unless the name says otherwise. Times are Unix seconds (UT);
/// dynamical time is derived with a ΔT approximation.
enum Ephemeris {
    static let degToRad = Double.pi / 180
    static let radToDeg = 180 / Double.pi
    static let auKm = 149_597_870.7
    static let earthEquatorialRadiusKm = 6378.14
    static let moonRadiusKm = 1737.4
    /// Mean motion of the Moon's elongation, degrees per day.
    static let meanElongationRate = 12.190749

    // MARK: Time

    @inline(__always)
    static func julianDayUT(unix: Double) -> Double {
        unix / 86_400 + 2_440_587.5
    }

    /// ΔT = TT − UT in seconds (Espenak & Meeus polynomial, 2005–2050, long-term parabola
    /// elsewhere). Errors of a few seconds are irrelevant at this module's precision.
    static func deltaT(julianDayUT jd: Double) -> Double {
        let year = 2000 + (jd - 2_451_545) / 365.25
        if year >= 2005, year <= 2050 {
            let t = year - 2000
            return 62.92 + 0.32217 * t + 0.005589 * t * t
        }
        let u = (year - 1820) / 100
        return -20 + 32 * u * u
    }

    /// Julian centuries of TT since J2000.0.
    @inline(__always)
    static func centuriesTT(unix: Double) -> Double {
        let jd = julianDayUT(unix: unix)
        return (jd + deltaT(julianDayUT: jd) / 86_400 - 2_451_545) / 36_525
    }

    // MARK: Helpers

    @inline(__always)
    static func normalize360(_ x: Double) -> Double {
        let r = x.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    @inline(__always)
    static func normalize180(_ x: Double) -> Double {
        let r = normalize360(x)
        return r >= 180 ? r - 360 : r
    }

    @inline(__always) static func sind(_ x: Double) -> Double { sin(x * degToRad) }
    @inline(__always) static func cosd(_ x: Double) -> Double { cos(x * degToRad) }

    // MARK: Nutation & obliquity

    struct Nutation {
        /// Nutation in longitude, degrees.
        var deltaPsi: Double
        /// True obliquity of the ecliptic, degrees.
        var epsilon: Double
    }

    static func nutation(T: Double) -> Nutation {
        let omega = 125.04452 - 1934.136261 * T
        let lSun = 280.4665 + 36_000.7698 * T
        let lMoon = 218.3165 + 481_267.8813 * T
        let dPsi = (-17.20 * sind(omega) - 1.32 * sind(2 * lSun) - 0.23 * sind(2 * lMoon)
            + 0.21 * sind(2 * omega)) / 3600
        let dEps = (9.20 * cosd(omega) + 0.57 * cosd(2 * lSun) + 0.10 * cosd(2 * lMoon)
            - 0.09 * cosd(2 * omega)) / 3600
        let eps0 = 23.439291111 - 0.013004167 * T - 1.639e-7 * T * T + 5.036e-7 * T * T * T
        return Nutation(deltaPsi: dPsi, epsilon: eps0 + dEps)
    }

    // MARK: Sun

    struct SunEcliptic {
        /// Apparent geocentric longitude (nutation + aberration), degrees.
        var longitude: Double
        /// Distance in AU.
        var distanceAU: Double
    }

    static func sun(T: Double, nutation n: Nutation) -> SunEcliptic {
        let l0 = 280.46646 + 36_000.76983 * T + 0.0003032 * T * T
        let m = 357.52911 + 35_999.05029 * T - 0.0001537 * T * T
        let e = 0.016708634 - 0.000042037 * T - 0.0000001267 * T * T
        let c = (1.914602 - 0.004817 * T - 0.000014 * T * T) * sind(m)
            + (0.019993 - 0.000101 * T) * sind(2 * m)
            + 0.000289 * sind(3 * m)
        let trueLongitude = l0 + c
        let nu = m + c
        let r = 1.000001018 * (1 - e * e) / (1 + e * cosd(nu))
        let aberration = -0.005691611 / r
        return SunEcliptic(longitude: normalize360(trueLongitude + n.deltaPsi + aberration), distanceAU: r)
    }

    // MARK: Moon

    struct MoonEcliptic {
        /// Apparent geocentric longitude (including nutation), degrees.
        var longitude: Double
        /// Geometric longitude referred to the mean equinox of date, degrees.
        var geometricLongitude: Double
        /// Geocentric latitude, degrees.
        var latitude: Double
        /// Earth–Moon centre distance, km.
        var distanceKm: Double
    }

    /// (D, M, M', F, Σl coefficient [1e-6°], Σr coefficient [1e-3 km]) — Meeus table 47.A.
    private static let lonDistTerms: [(Int8, Int8, Int8, Int8, Int32, Int32)] = [
        (0, 0, 1, 0, 6_288_774, -20_905_355),
        (2, 0, -1, 0, 1_274_027, -3_699_111),
        (2, 0, 0, 0, 658_314, -2_955_968),
        (0, 0, 2, 0, 213_618, -569_925),
        (0, 1, 0, 0, -185_116, 48_888),
        (0, 0, 0, 2, -114_332, -3_149),
        (2, 0, -2, 0, 58_793, 246_158),
        (2, -1, -1, 0, 57_066, -152_138),
        (2, 0, 1, 0, 53_322, -170_733),
        (2, -1, 0, 0, 45_758, -204_586),
        (0, 1, -1, 0, -40_923, -129_620),
        (1, 0, 0, 0, -34_720, 108_743),
        (0, 1, 1, 0, -30_383, 104_755),
        (2, 0, 0, -2, 15_327, 10_321),
        (0, 0, 1, 2, -12_528, 0),
        (0, 0, 1, -2, 10_980, 79_661),
        (4, 0, -1, 0, 10_675, -34_782),
        (0, 0, 3, 0, 10_034, -23_210),
        (4, 0, -2, 0, 8_548, -21_636),
        (2, 1, -1, 0, -7_888, 24_208),
        (2, 1, 0, 0, -6_766, 30_824),
        (1, 0, -1, 0, -5_163, -8_379),
        (1, 1, 0, 0, 4_987, -16_675),
        (2, -1, 1, 0, 4_036, -12_831),
        (2, 0, 2, 0, 3_994, -10_445),
        (4, 0, 0, 0, 3_861, -11_650),
        (2, 0, -3, 0, 3_665, 14_403),
        (0, 1, -2, 0, -2_689, -7_003),
        (2, 0, -1, 2, -2_602, 0),
        (2, -1, -2, 0, 2_390, 10_056),
        (1, 0, 1, 0, -2_348, 6_322),
        (2, -2, 0, 0, 2_236, -9_884),
        (0, 1, 2, 0, -2_120, 5_751),
        (0, 2, 0, 0, -2_069, 0),
        (2, -2, -1, 0, 2_048, -4_950),
        (2, 0, 1, -2, -1_773, 4_130),
        (2, 0, 0, 2, -1_595, 0),
        (4, -1, -1, 0, 1_215, -3_958),
        (0, 0, 2, 2, -1_110, 0),
        (3, 0, -1, 0, -892, 3_258),
        (2, 1, 1, 0, -810, 2_616),
        (4, -1, -2, 0, 759, -1_897),
        (0, 2, -1, 0, -713, -2_117),
        (2, 2, -1, 0, -700, 2_354),
        (2, 1, -2, 0, 691, 0),
        (2, -1, 0, -2, 596, 0),
        (4, 0, 1, 0, 549, -1_423),
        (0, 0, 4, 0, 537, -1_117),
        (4, -1, 0, 0, 520, -1_571),
        (1, 0, -2, 0, -487, -1_739),
        (2, 1, 0, -2, -399, 0),
        (0, 0, 2, -2, -381, -4_421),
        (1, 1, 1, 0, 351, 0),
        (3, 0, -2, 0, -340, 0),
        (4, 0, -3, 0, 330, 0),
        (2, -1, 2, 0, 327, 0),
        (0, 2, 1, 0, -323, 1_165),
        (1, 1, -1, 0, 299, 0),
        (2, 0, 3, 0, 294, 0),
        (2, 0, -1, -2, 0, 8_752),
    ]

    /// (D, M, M', F, Σb coefficient [1e-6°]) — largest 30 terms of Meeus table 47.B.
    private static let latTerms: [(Int8, Int8, Int8, Int8, Int32)] = [
        (0, 0, 0, 1, 5_128_122),
        (0, 0, 1, 1, 280_602),
        (0, 0, 1, -1, 277_693),
        (2, 0, 0, -1, 173_237),
        (2, 0, -1, 1, 55_413),
        (2, 0, -1, -1, 46_271),
        (2, 0, 0, 1, 32_573),
        (0, 0, 2, 1, 17_198),
        (2, 0, 1, -1, 9_266),
        (0, 0, 2, -1, 8_822),
        (2, -1, 0, -1, 8_216),
        (2, 0, -2, -1, 4_324),
        (2, 0, 1, 1, 4_200),
        (2, 1, 0, -1, -3_359),
        (2, -1, -1, 1, 2_463),
        (2, -1, 0, 1, 2_211),
        (2, -1, -1, -1, 2_065),
        (0, 1, -1, -1, -1_870),
        (4, 0, -1, -1, 1_828),
        (0, 1, 0, 1, -1_794),
        (0, 0, 0, 3, -1_749),
        (0, 1, -1, 1, -1_565),
        (1, 0, 0, 1, -1_491),
        (0, 1, 1, 1, -1_475),
        (0, 1, 1, -1, -1_410),
        (0, 1, 0, -1, -1_344),
        (1, 0, 0, -1, -1_335),
        (0, 0, 3, 1, 1_107),
        (4, 0, 0, -1, 1_021),
        (4, 0, -1, 1, 833),
    ]

    static func moon(T: Double, nutation n: Nutation) -> MoonEcliptic {
        let T2 = T * T, T3 = T2 * T, T4 = T3 * T
        let lp = 218.3164477 + 481_267.88123421 * T - 0.0015786 * T2 + T3 / 538_841 - T4 / 65_194_000
        let d = 297.8501921 + 445_267.1114034 * T - 0.0018819 * T2 + T3 / 545_868 - T4 / 113_065_000
        let m = 357.5291092 + 35_999.0502909 * T - 0.0001536 * T2 + T3 / 24_490_000
        let mp = 134.9633964 + 477_198.8675055 * T + 0.0087414 * T2 + T3 / 69_699 - T4 / 14_712_000
        let f = 93.2720950 + 483_202.0175233 * T - 0.0036539 * T2 - T3 / 3_526_000 + T4 / 863_310_000
        let a1 = 119.75 + 131.849 * T
        let a2 = 53.09 + 479_264.290 * T
        let a3 = 313.45 + 481_266.484 * T
        let e = 1 - 0.002516 * T - 0.0000074 * T2
        let e2 = e * e

        let dR = normalize360(d) * degToRad
        let mR = normalize360(m) * degToRad
        let mpR = normalize360(mp) * degToRad
        let fR = normalize360(f) * degToRad

        var sumL = 0.0, sumR = 0.0, sumB = 0.0
        for (cd, cm, cmp, cf, cl, cr) in lonDistTerms {
            let arg = Double(cd) * dR + Double(cm) * mR + Double(cmp) * mpR + Double(cf) * fR
            let scale: Double = switch abs(cm) { case 1: e; case 2: e2; default: 1 }
            if cl != 0 { sumL += Double(cl) * scale * sin(arg) }
            if cr != 0 { sumR += Double(cr) * scale * cos(arg) }
        }
        for (cd, cm, cmp, cf, cb) in latTerms {
            let arg = Double(cd) * dR + Double(cm) * mR + Double(cmp) * mpR + Double(cf) * fR
            let scale: Double = switch abs(cm) { case 1: e; case 2: e2; default: 1 }
            sumB += Double(cb) * scale * sin(arg)
        }
        sumL += 3958 * sind(a1) + 1962 * sind(lp - f) + 318 * sind(a2)
        sumB += -2235 * sind(lp) + 382 * sind(a3) + 175 * sind(a1 - f) + 175 * sind(a1 + f)
            + 127 * sind(lp - mp) - 115 * sind(lp + mp)

        let geometric = normalize360(lp + sumL / 1_000_000)
        return MoonEcliptic(
            longitude: normalize360(geometric + n.deltaPsi),
            geometricLongitude: geometric,
            latitude: sumB / 1_000_000,
            distanceKm: 385_000.56 + sumR / 1000
        )
    }

    // MARK: Coordinates

    struct Equatorial {
        var rightAscension: Double
        var declination: Double
    }

    static func equatorial(longitude: Double, latitude: Double, obliquity eps: Double) -> Equatorial {
        let l = longitude * degToRad, b = latitude * degToRad, e = eps * degToRad
        let sinL = sin(l), cosE = cos(e), sinE = sin(e)
        let ra = atan2(sinL * cosE - tan(b) * sinE, cos(l))
        let dec = asin(sin(b) * cosE + cos(b) * sinE * sinL)
        return Equatorial(rightAscension: normalize360(ra * radToDeg), declination: dec * radToDeg)
    }

    /// Greenwich apparent sidereal time, degrees.
    static func apparentSiderealTime(unix: Double, nutation n: Nutation) -> Double {
        let jd = julianDayUT(unix: unix)
        let d = jd - 2_451_545
        let t = d / 36_525
        let gmst = 280.46061837 + 360.98564736629 * d + 0.000387933 * t * t - t * t * t / 38_710_000
        return normalize360(gmst + n.deltaPsi * cosd(n.epsilon))
    }

    /// Geocentric horizontal coordinates. `lst` = local apparent sidereal time.
    static func horizontal(
        _ eq: Equatorial, latitude: Double, localSiderealTime lst: Double
    ) -> (altitude: Double, azimuth: Double) {
        let h = (lst - eq.rightAscension) * degToRad
        let phi = latitude * degToRad
        let dec = eq.declination * degToRad
        let sinPhi = sin(phi), cosPhi = cos(phi), sinDec = sin(dec), cosDec = cos(dec), cosH = cos(h)
        let alt = asin(max(-1, min(1, sinPhi * sinDec + cosPhi * cosDec * cosH)))
        let az = atan2(-cosDec * sin(h), sinDec * cosPhi - cosDec * sinPhi * cosH)
        return (alt * radToDeg, normalize360(az * radToDeg))
    }

    // MARK: Composite positions

    struct SunState {
        var altitude: Double
        var azimuth: Double
        /// Local hour angle in [-180, 180), degrees.
        var hourAngle: Double
    }

    static func sunState(unix: Double, latitude: Double, longitude: Double) -> SunState {
        let T = centuriesTT(unix: unix)
        let n = nutation(T: T)
        let s = sun(T: T, nutation: n)
        let eq = equatorial(longitude: s.longitude, latitude: 0, obliquity: n.epsilon)
        let lst = apparentSiderealTime(unix: unix, nutation: n) + longitude
        let hz = horizontal(eq, latitude: latitude, localSiderealTime: lst)
        return SunState(
            altitude: hz.altitude, azimuth: hz.azimuth,
            hourAngle: normalize180(lst - eq.rightAscension)
        )
    }

    @inline(__always)
    static func sunAltitude(unix: Double, latitude: Double, longitude: Double) -> Double {
        sunState(unix: unix, latitude: latitude, longitude: longitude).altitude
    }

    struct MoonState {
        /// Topocentric true (airless) altitude of the centre, degrees.
        var altitude: Double
        var azimuth: Double
        var distanceKm: Double

        /// Topocentric altitude of the centre when the upper limb touches the apparent
        /// horizon: −(34′ standard refraction + semi-diameter).
        var riseSetAltitude: Double {
            -(0.5667 + asin(Ephemeris.moonRadiusKm / distanceKm) * Ephemeris.radToDeg)
        }
    }

    static func moonState(unix: Double, latitude: Double, longitude: Double) -> MoonState {
        let T = centuriesTT(unix: unix)
        let n = nutation(T: T)
        let m = moon(T: T, nutation: n)
        let eq = equatorial(longitude: m.longitude, latitude: m.latitude, obliquity: n.epsilon)
        let lst = apparentSiderealTime(unix: unix, nutation: n) + longitude
        let hz = horizontal(eq, latitude: latitude, localSiderealTime: lst)
        // Topocentric parallax in the vertical plane: shift the observer from the geocentre
        // to the surface (geocentric radius of the reference ellipsoid at this latitude).
        let rho = earthEquatorialRadiusKm * (0.998_327 + 0.001_676 * cosd(2 * latitude))
        let h = hz.altitude * degToRad
        let topo = atan2(m.distanceKm * sin(h) - rho, m.distanceKm * cos(h)) * radToDeg
        return MoonState(altitude: topo, azimuth: hz.azimuth, distanceKm: m.distanceKm)
    }

    struct LunarPhaseState {
        /// Apparent Moon − Sun longitude in [0, 360).
        var elongationLongitude: Double
        /// Illuminated fraction 0...1.
        var illumination: Double
    }

    static func lunarPhase(unix: Double) -> LunarPhaseState {
        let T = centuriesTT(unix: unix)
        let n = nutation(T: T)
        let s = sun(T: T, nutation: n)
        let m = moon(T: T, nutation: n)
        let dl = m.longitude - s.longitude
        // Meeus 48.2/48.3/48.1: geocentric elongation → selenocentric phase angle.
        let cosPsi = max(-1, min(1, cosd(m.latitude) * cosd(dl)))
        let psi = acos(cosPsi)
        let rKm = s.distanceAU * auKm
        let i = atan2(rKm * sin(psi), m.distanceKm - rKm * cosPsi)
        return LunarPhaseState(
            elongationLongitude: normalize360(dl),
            illumination: (1 + cos(i)) / 2
        )
    }

    @inline(__always)
    static func elongation(unix: Double) -> Double {
        let T = centuriesTT(unix: unix)
        let n = nutation(T: T)
        return normalize360(moon(T: T, nutation: n).longitude - sun(T: T, nutation: n).longitude)
    }
}
