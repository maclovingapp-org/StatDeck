import Foundation
import Testing
@testable import StatDeckCore

@Suite("Fan control policy")
struct FanPolicyTests {
    private let limits = FanLimits(fanCount: 2, minimumRPM: [0: 1_200, 1: 1_300], maximumRPM: [0: 5_000, 1: 5_500],
                                   knownSensorIDs: ["hid:PMU tdie1"])

    private func curve(_ pairs: [(Double, Double)]) -> [FanCurvePoint] {
        pairs.map { FanCurvePoint(temperature: $0.0, fraction: $0.1) }
    }

    private func curveError(_ points: [FanCurvePoint]) -> FanPolicyError? {
        do {
            try FanControlPolicy.validateCurve(points)
            return nil
        } catch {
            return error
        }
    }

    private func requestError(_ request: FanRequest) -> FanPolicyError? {
        do {
            try FanControlPolicy.validate(request, limits: limits)
            return nil
        } catch {
            return error
        }
    }

    // MARK: Curves

    @Test func validCurvesPass() {
        #expect(curveError(curve([(40, 0), (80, 1)])) == nil)
        #expect(curveError(curve([(20, 0), (30, 0), (40, 0.1), (50, 0.2), (60, 0.4), (70, 0.6), (80, 0.8), (105, 1)])) == nil)
    }

    @Test func tooShortAndTooLongCurves() {
        #expect(curveError([]) == .curveTooShort)
        #expect(curveError(curve([(50, 0.5)])) == .curveTooShort)
        let nine = (0..<9).map { FanCurvePoint(temperature: 30 + Double($0) * 5, fraction: Double($0) / 8) }
        #expect(curveError(nine) == .curveTooLong)
    }

    @Test func nonMonotonicCurves() {
        #expect(curveError(curve([(40, 0.2), (40, 0.5)])) == .curveNotMonotonic)      // repeated temperature
        #expect(curveError(curve([(60, 0.2), (40, 0.5)])) == .curveNotMonotonic)      // temperature goes back
        #expect(curveError(curve([(40, 0.6), (60, 0.5)])) == .curveNotMonotonic)      // fan slows as it heats
    }

    @Test func outOfRangeCurves() {
        #expect(curveError(curve([(10, 0), (80, 1)])) == .curveOutOfRange)
        #expect(curveError(curve([(40, 0), (110, 1)])) == .curveOutOfRange)
        #expect(curveError(curve([(40, -0.1), (80, 1)])) == .curveOutOfRange)
        #expect(curveError(curve([(40, 0), (80, 1.2)])) == .curveOutOfRange)
    }

    @Test func nonFiniteCurves() {
        #expect(curveError(curve([(.nan, 0), (80, 1)])) == .nonFinite)
        #expect(curveError(curve([(40, 0), (80, .infinity)])) == .nonFinite)
        #expect(curveError(curve([(40, 0), (-.infinity, 1)])) == .nonFinite)
    }

    // MARK: Requests

    @Test func fixedSpeedMustStayWithinTheFansRange() {
        #expect(requestError(.setMode(fanID: 0, mode: .fixedMinimum(rpm: 2_000))) == nil)
        #expect(requestError(.setMode(fanID: 0, mode: .fixedMinimum(rpm: 1_200))) == nil)
        #expect(requestError(.setMode(fanID: 0, mode: .fixedMinimum(rpm: 1_000))) ==
                .belowAutomaticBaseline(requested: 1_000, minimum: 1_200))
        #expect(requestError(.setMode(fanID: 1, mode: .fixedMinimum(rpm: 1_250))) ==
                .belowAutomaticBaseline(requested: 1_250, minimum: 1_300))
        #expect(requestError(.setMode(fanID: 0, mode: .fixedMinimum(rpm: 6_000))) ==
                .aboveMaximum(requested: 6_000, maximum: 5_000))
        #expect(requestError(.setMode(fanID: 0, mode: .fixedMinimum(rpm: .nan))) == .nonFinite)
    }

    @Test func unknownFansAndSensorsAreRejected() {
        #expect(requestError(.setMode(fanID: 2, mode: .automatic)) == .unknownFan(2))
        #expect(requestError(.setMode(fanID: -1, mode: .fixedMinimum(rpm: 2_000))) == .unknownFan(-1))
        #expect(requestError(.returnToAutomatic(fanID: 7)) == .unknownFan(7))
        #expect(requestError(.setMode(fanID: 0, mode: .curve(sensorID: "smc:TXXX", points: curve([(40, 0), (80, 1)])))) ==
                .unknownSensor("smc:TXXX"))
    }

    @Test func safeRequestsAreAccepted() {
        #expect(requestError(.readStatus) == nil)
        #expect(requestError(.returnToAutomatic(fanID: nil)) == nil)
        #expect(requestError(.returnToAutomatic(fanID: 1)) == nil)
        #expect(requestError(.setMode(fanID: 1, mode: .automatic)) == nil)
        #expect(requestError(.setMode(fanID: 1, mode: .curve(sensorID: "hid:PMU tdie1", points: curve([(40, 0), (80, 1)])))) == nil)
        #expect(requestError(.setMode(fanID: 1, mode: .curve(sensorID: "hid:PMU tdie1", points: curve([(80, 0), (40, 1)])))) ==
                .curveNotMonotonic)
    }

    @Test func fanWithoutPublishedLimitsCannotBeDriven() {
        let bare = FanLimits(fanCount: 1, minimumRPM: [:], maximumRPM: [:], knownSensorIDs: [])
        #expect(throws: FanPolicyError.aboveMaximum(requested: 100, maximum: 0)) {
            try FanControlPolicy.validate(.setMode(fanID: 0, mode: .fixedMinimum(rpm: 100)), limits: bare)
        }
    }

    @Test func requestsRoundTripThroughCodable() throws {
        let requests: [FanRequest] = [.readStatus, .returnToAutomatic(fanID: nil), .returnToAutomatic(fanID: 1),
                                      .setMode(fanID: 0, mode: .fixedMinimum(rpm: 2_000)),
                                      .setMode(fanID: 1, mode: .curve(sensorID: "s", points: curve([(40, 0), (80, 1)])))]
        #expect(try JSONDecoder().decode([FanRequest].self, from: JSONEncoder().encode(requests)) == requests)
    }

    // MARK: Targets and ramps

    @Test func targetInterpolatesBetweenPoints() {
        let points = curve([(40, 0), (60, 0.2), (80, 1)])
        #expect(FanControlPolicy.targetRPM(temperature: 30, points: points, minimum: 1_200, maximum: 5_000) == 1_200)
        #expect(FanControlPolicy.targetRPM(temperature: 40, points: points, minimum: 1_200, maximum: 5_000) == 1_200)
        #expect(abs(FanControlPolicy.targetRPM(temperature: 50, points: points, minimum: 1_200, maximum: 5_000) - 1_580) < 1e-9)
        #expect(abs(FanControlPolicy.targetRPM(temperature: 60, points: points, minimum: 1_200, maximum: 5_000) - 1_960) < 1e-9)
        #expect(abs(FanControlPolicy.targetRPM(temperature: 70, points: points, minimum: 1_200, maximum: 5_000) - 3_480) < 1e-9)
        #expect(FanControlPolicy.targetRPM(temperature: 95, points: points, minimum: 1_200, maximum: 5_000) == 5_000)
    }

    @Test func targetIsNeverBelowTheMinimumOrAboveTheMaximum() {
        let points = curve([(30, 0), (50, 0.3), (70, 0.7), (90, 1)])
        var previous = -Double.infinity
        for temperature in stride(from: -10.0, through: 130, by: 0.5) {
            let rpm = FanControlPolicy.targetRPM(temperature: temperature, points: points, minimum: 1_200, maximum: 5_000)
            #expect((1_200...5_000).contains(rpm))
            #expect(rpm >= previous)
            previous = rpm
        }
        #expect(FanControlPolicy.targetRPM(temperature: 60, points: [], minimum: 1_200, maximum: 5_000) == 1_200)
        // Even an out-of-range fraction cannot push below the baseline.
        let bad = curve([(40, -1), (80, -0.5)])
        #expect(FanControlPolicy.targetRPM(temperature: 60, points: bad, minimum: 1_200, maximum: 5_000) == 1_200)
    }

    @Test func rampLimitsTheRateOfChange() {
        let step = FanControlPolicy.maximumRampRPMPerSecond
        #expect(FanControlPolicy.ramp(current: 1_000, target: 3_000, elapsed: 1) == 1_000 + step)
        #expect(FanControlPolicy.ramp(current: 3_000, target: 1_000, elapsed: 1) == 3_000 - step)
        #expect(FanControlPolicy.ramp(current: 1_000, target: 3_000, elapsed: 100) == 3_000)
        #expect(FanControlPolicy.ramp(current: 3_000, target: 1_000, elapsed: 100) == 1_000)
        #expect(FanControlPolicy.ramp(current: 1_000, target: 3_000, elapsed: -5) == 1_000)
        #expect(FanControlPolicy.ramp(current: 2_000, target: 2_000, elapsed: 1) == 2_000)
    }

    @Test func safetyConstantsAreSane() {
        #expect(FanControlPolicy.emergencyTemperature <= FanControlPolicy.curveTemperatureRange.upperBound)
        #expect(FanControlPolicy.hysteresisCelsius > 0)
        #expect(FanControlPolicy.maximumCurvePoints >= 2)
    }

    // MARK: Availability

    @Test func adHocBuildsNeverOfferFanControl() {
        let adHoc = FanControlPolicy.unavailabilityReason(hasDeveloperIDSignature: false, helperInstalled: true, fanCount: 2)
        #expect(adHoc?.contains("ad hoc") == true)
        #expect(FanControlPolicy.unavailabilityReason(hasDeveloperIDSignature: false, helperInstalled: false, fanCount: 2) == adHoc)
    }

    @Test func otherUnavailabilityReasons() {
        let fanless = FanControlPolicy.unavailabilityReason(hasDeveloperIDSignature: true, helperInstalled: true, fanCount: 0)
        #expect(fanless?.contains("no fans") == true)
        #expect(FanControlPolicy.unavailabilityReason(hasDeveloperIDSignature: false, helperInstalled: false, fanCount: 0) == fanless)
        #expect(FanControlPolicy.unavailabilityReason(hasDeveloperIDSignature: true, helperInstalled: false, fanCount: 2) != nil)
        #expect(FanControlPolicy.unavailabilityReason(hasDeveloperIDSignature: true, helperInstalled: true, fanCount: 2) == nil)
    }
}
