import Testing
@testable import StatDeckCore

@Suite struct AvailabilityTests {
    @Test func measuredWithoutValueIsUnavailable() {
        let m = Measured<Double>(nil)
        #expect(m.value == nil)
        #expect(!m.availability.isUsable)
    }

    @Test func unsupportedHidesValue() {
        let m = Measured<Double>(42, .unsupported("No sensor"))
        #expect(m.value == nil)
        #expect(m.availability.explanation == "No sensor")
    }
}
