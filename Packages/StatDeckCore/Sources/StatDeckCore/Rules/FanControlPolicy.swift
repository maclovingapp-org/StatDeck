import Foundation

/// The typed, auditable request vocabulary a privileged fan helper would accept, plus the
/// validation it must apply. StatDeck ships this policy and its tests so that the safety
/// rules are defined and verified independently of any helper. In a locally ad-hoc signed
/// build the helper cannot authenticate its client, so fan control stays unavailable.
public struct FanCurvePoint: Sendable, Hashable, Codable {
    public var temperature: Double   // °C
    public var fraction: Double      // 0...1 between the fan's minimum and maximum
    public init(temperature: Double, fraction: Double) { self.temperature = temperature; self.fraction = fraction }
}

public enum FanMode: Sendable, Hashable, Codable {
    case automatic
    case fixedMinimum(rpm: Double)
    case curve(sensorID: String, points: [FanCurvePoint])
}

public enum FanRequest: Sendable, Hashable, Codable {
    case readStatus
    case setMode(fanID: Int, mode: FanMode)
    case returnToAutomatic(fanID: Int?)
}

public struct FanLimits: Sendable, Hashable {
    public var fanCount: Int
    public var minimumRPM: [Int: Double]    // Apple's automatic baseline per fan
    public var maximumRPM: [Int: Double]
    public var knownSensorIDs: Set<String>
    public init(fanCount: Int, minimumRPM: [Int: Double], maximumRPM: [Int: Double], knownSensorIDs: Set<String>) {
        self.fanCount = fanCount; self.minimumRPM = minimumRPM; self.maximumRPM = maximumRPM; self.knownSensorIDs = knownSensorIDs
    }
}

public enum FanPolicyError: Error, Equatable, Sendable {
    case unknownFan(Int)
    case belowAutomaticBaseline(requested: Double, minimum: Double)
    case aboveMaximum(requested: Double, maximum: Double)
    case unknownSensor(String)
    case curveTooShort
    case curveNotMonotonic
    case curveOutOfRange
    case curveTooLong
    case nonFinite
}

public enum FanControlPolicy {
    public static let curveTemperatureRange: ClosedRange<Double> = 20...105
    public static let maximumCurvePoints = 8
    /// Hysteresis applied when a curve would lower the fan, to avoid oscillation.
    public static let hysteresisCelsius = 3.0
    /// Largest RPM change per second when ramping.
    public static let maximumRampRPMPerSecond = 400.0
    /// Above this SoC temperature every fan returns to automatic system control.
    public static let emergencyTemperature = 100.0

    public static func validate(_ request: FanRequest, limits: FanLimits) throws(FanPolicyError) {
        switch request {
        case .readStatus:
            return
        case .returnToAutomatic(let fanID):
            if let fanID, !(0..<limits.fanCount).contains(fanID) { throw .unknownFan(fanID) }
        case .setMode(let fanID, let mode):
            guard (0..<limits.fanCount).contains(fanID) else { throw .unknownFan(fanID) }
            let minimum = limits.minimumRPM[fanID] ?? 0
            let maximum = limits.maximumRPM[fanID] ?? 0
            switch mode {
            case .automatic:
                return
            case .fixedMinimum(let rpm):
                guard rpm.isFinite else { throw .nonFinite }
                if rpm < minimum { throw .belowAutomaticBaseline(requested: rpm, minimum: minimum) }
                if rpm > maximum { throw .aboveMaximum(requested: rpm, maximum: maximum) }
            case .curve(let sensorID, let points):
                guard limits.knownSensorIDs.contains(sensorID) else { throw .unknownSensor(sensorID) }
                try validateCurve(points)
            }
        }
    }

    public static func validateCurve(_ points: [FanCurvePoint]) throws(FanPolicyError) {
        guard points.count >= 2 else { throw .curveTooShort }
        guard points.count <= maximumCurvePoints else { throw .curveTooLong }
        for point in points {
            guard point.temperature.isFinite, point.fraction.isFinite else { throw .nonFinite }
            guard curveTemperatureRange.contains(point.temperature), (0...1).contains(point.fraction) else { throw .curveOutOfRange }
        }
        for (a, b) in zip(points, points.dropFirst()) {
            guard b.temperature > a.temperature, b.fraction >= a.fraction else { throw .curveNotMonotonic }
        }
    }

    /// Target RPM for a temperature: never below the automatic baseline.
    public static func targetRPM(temperature: Double, points: [FanCurvePoint], minimum: Double, maximum: Double) -> Double {
        guard let first = points.first, let last = points.last else { return minimum }
        let fraction: Double
        if temperature <= first.temperature { fraction = first.fraction }
        else if temperature >= last.temperature { fraction = last.fraction }
        else {
            let upperIndex = points.firstIndex { $0.temperature >= temperature }!
            let a = points[upperIndex - 1], b = points[upperIndex]
            let t = (temperature - a.temperature) / (b.temperature - a.temperature)
            fraction = a.fraction + (b.fraction - a.fraction) * t
        }
        return max(minimum, min(maximum, minimum + (maximum - minimum) * fraction))
    }

    /// Moves `current` toward `target` by at most the ramp limit for `elapsed` seconds.
    public static func ramp(current: Double, target: Double, elapsed: Double) -> Double {
        let step = maximumRampRPMPerSecond * max(0, elapsed)
        if target > current { return min(target, current + step) }
        return max(target, current - step)
    }

    /// Why fan control is unavailable on this build/Mac, or nil if it could be offered.
    public static func unavailabilityReason(hasDeveloperIDSignature: Bool, helperInstalled: Bool, fanCount: Int) -> String? {
        if fanCount == 0 { return String(localized: "This Mac has no fans that report to the System Management Controller.") }
        if !hasDeveloperIDSignature {
            return String(localized: "Fan control needs a privileged helper that verifies StatDeck's code signature before accepting any request. This build is signed locally (ad hoc), so that verification cannot be made secure. StatDeck therefore leaves fan control to macOS and only monitors fan speeds.")
        }
        if !helperInstalled { return String(localized: "The fan-control helper is not installed.") }
        return nil
    }
}
