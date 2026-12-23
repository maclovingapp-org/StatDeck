import Foundation
import Testing
@testable import StatDeckCore

@Suite("NVMe disk health")
struct DiskHealthTests {
    private func values(criticalWarning: UInt8 = 0, kelvin: Double = 313.15, spare: UInt8 = 100, spareThreshold: UInt8 = 10,
                        used: UInt8 = 3, read: Double = 1_000, written: Double = 2_000, mediaErrors: Double = 0) -> NVMeHealthValues {
        NVMeHealthValues(criticalWarning: criticalWarning, temperatureKelvin: kelvin, availableSpare: spare,
                         availableSpareThreshold: spareThreshold, percentageUsed: used, dataUnitsRead: read,
                         dataUnitsWritten: written, powerCycles: 321, powerOnHours: 4_567, unsafeShutdowns: 12,
                         mediaErrors: mediaErrors)
    }

    @Test func healthyDriveConversion() throws {
        let h = DiskHealthMath.health(from: values(), bsdName: "disk0", model: "APPLE SSD")
        #expect(h.status == .good)
        #expect(h.bsdName == "disk0" && h.model == "APPLE SSD")
        let celsius = try #require(h.temperatureCelsius)
        #expect(abs(celsius - 40) < 1e-9)
        #expect(h.percentageUsed == 0.03)
        #expect(h.availableSpare == 1.0)
        #expect(h.availableSpareThreshold == 0.1)
        #expect(h.powerOnHours == 4_567 && h.powerCycles == 321 && h.unsafeShutdowns == 12 && h.mediaErrors == 0)
    }

    @Test func bytesFromDataUnitsUseThousandsOf512ByteBlocks() {
        #expect(DiskHealthMath.bytesPerDataUnit == 512_000)
        let h = DiskHealthMath.health(from: values(read: 1_000, written: 2_000), bsdName: "disk0", model: nil)
        #expect(h.bytesRead == 512_000_000)
        #expect(h.bytesWritten == 1_024_000_000)
    }

    @Test(arguments: [0.0, 100.0, 500.0])
    func implausibleTemperaturesAreDiscarded(kelvin: Double) {
        // 0 K means "not reported"; 100 K is −173 °C and 500 K is 227 °C, both outside the sane range.
        let h = DiskHealthMath.health(from: values(kelvin: kelvin), bsdName: "disk0", model: nil)
        #expect(h.temperatureCelsius == nil)
    }

    @Test func anyCriticalWarningBitMeansFailing() {
        for bit in 0..<8 {
            #expect(DiskHealthMath.status(for: values(criticalWarning: 1 << bit)) == .failing)
        }
    }

    @Test func spareBelowThresholdMeansFailing() {
        #expect(DiskHealthMath.status(for: values(spare: 9, spareThreshold: 10)) == .failing)
        #expect(DiskHealthMath.status(for: values(spare: 10, spareThreshold: 10)) == .good)
        // A zero threshold means the drive did not report one; it cannot be "below" it.
        #expect(DiskHealthMath.status(for: values(spare: 0, spareThreshold: 0)) == .good)
    }

    @Test func wearOrMediaErrorsNeedAttention() {
        #expect(DiskHealthMath.status(for: values(used: 89)) == .good)
        #expect(DiskHealthMath.status(for: values(used: 90)) == .attention)
        #expect(DiskHealthMath.status(for: values(used: 255)) == .attention)
        #expect(DiskHealthMath.status(for: values(mediaErrors: 1)) == .attention)
    }

    @Test func failingTakesPrecedenceOverAttention() {
        #expect(DiskHealthMath.status(for: values(criticalWarning: 0x04, used: 95, mediaErrors: 3)) == .failing)
    }

    @Test func criticalWarningDescriptions() {
        #expect(DiskHealthMath.criticalWarningDescriptions(0).isEmpty)
        #expect(DiskHealthMath.criticalWarningDescriptions(0x1F).count == 5)
        #expect(DiskHealthMath.criticalWarningDescriptions(0x01) == ["Available spare is below threshold"])
        #expect(DiskHealthMath.criticalWarningDescriptions(0x02) == ["Temperature is outside the safe range"])
        #expect(DiskHealthMath.criticalWarningDescriptions(0x04) == ["Reliability is degraded by media errors"])
        #expect(DiskHealthMath.criticalWarningDescriptions(0x08) == ["Media is in read-only mode"])
        #expect(DiskHealthMath.criticalWarningDescriptions(0x10) == ["Volatile memory backup has failed"])
        #expect(DiskHealthMath.criticalWarningDescriptions(0x0A).count == 2)
        // Reserved bits carry no documented meaning and are not described.
        #expect(DiskHealthMath.criticalWarningDescriptions(0xE0).isEmpty)
    }

    @Test func statusFeedsDiskHealthRules() {
        var context = RuleContext()
        let failing = DiskHealthMath.health(from: values(criticalWarning: 0x08), bsdName: "disk0", model: nil)
        context.diskHealth = DiskHealthSnapshot(disks: [failing], note: .available)
        #expect(context.value(for: .diskHealth(bsdName: "disk0"), now: Date()) == .text("failing"))
        #expect(context.value(for: .diskTemperature(bsdName: "disk0"), now: Date()).number.map { abs($0 - 40) < 1e-9 } == true)
        #expect(context.value(for: .diskHealth(bsdName: "disk9"), now: Date()) == .unavailable)
    }
}
