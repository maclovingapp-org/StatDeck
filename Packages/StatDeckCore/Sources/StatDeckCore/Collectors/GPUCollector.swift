import Foundation
import IOKit

/// GPU utilisation from each IOAccelerator's `PerformanceStatistics` dictionary, plus
/// frequency and power from the shared IOReport telemetry.
public actor GPUCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .gpu
    private let telemetry: PowerTelemetry?

    public init(telemetry: PowerTelemetry?) {
        self.telemetry = telemetry
    }

    public func resetBaseline() {}

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        var devices: [GPUDevice] = []
        let reading = await telemetry?.reading()
        let noTemperature = Measured<Double>.unsupported(String(localized: "No validated GPU temperature sensor is exposed on this Mac. SoC die temperatures are listed under Sensors."))

        IORegistry.forEachService(className: "IOAccelerator") { service in
            guard let stats = IORegistry.property("PerformanceStatistics", of: service) as? [String: Any] else { return }
            let id = String(IORegistry.entryID(of: service))
            let props: [String: Any] = ["model": IORegistry.property("model", of: service) as Any,
                                        "IOClass": IORegistry.property("IOClass", of: service) as Any]
            let name = (props["model"] as? String)
                ?? (IORegistry.searchProperty("model", of: service, parents: true) as? Data).flatMap { String(data: $0, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters) }
                ?? (props["IOClass"] as? String) ?? String(localized: "GPU")

            func percent(_ key: String) -> Measured<Double> {
                guard let value = stats.double(key) else {
                    return .unsupported(String(localized: "This GPU driver does not publish \(key)."))
                }
                return Measured(min(1, max(0, value / 100)))
            }
            let inUse = stats.double("In use system memory")
            let allocated = stats.double("Alloc system memory")
            let isIntegrated = (props["IOClass"] as? String)?.hasPrefix("AGX") ?? false

            let frequency = reading?.gpuFrequencyMHz
                ?? .unsupported(String(localized: "GPU frequency is not exposed on this Mac."))
            let power = reading?.gpuWatts
                ?? .unsupported(String(localized: "GPU power is not exposed on this Mac."))

            devices.append(GPUDevice(
                id: id, name: name,
                utilization: percent("Device Utilization %"),
                rendererUtilization: percent("Renderer Utilization %"),
                tilerUtilization: percent("Tiler Utilization %"),
                memoryInUse: inUse.map { Measured($0) } ?? .unsupported(String(localized: "Not published by this GPU driver.")),
                memoryAllocated: allocated.map { Measured($0) } ?? .unsupported(String(localized: "Not published by this GPU driver.")),
                frequencyMHz: isIntegrated ? frequency : .unsupported(String(localized: "Frequency is only read for the integrated Apple GPU.")),
                powerWatts: isIntegrated ? power : .unsupported(String(localized: "Power is only read for the integrated Apple GPU.")),
                temperature: noTemperature,
                isIntegrated: isIntegrated))
        }
        let frameRate = Measured<Double>.unsupported(String(localized: "macOS has no public interface for a system-wide frame rate. Apps can measure their own frames only."))
        return .gpu(GPUSnapshot(devices: devices, frameRate: frameRate))
    }
}
