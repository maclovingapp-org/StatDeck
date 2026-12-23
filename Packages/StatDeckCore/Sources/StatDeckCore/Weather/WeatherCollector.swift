import Foundation

/// Adapts `WeatherService` to the sampling coordinator. Weather refreshes on a cadence of
/// minutes; the coordinator treats it as a slow domain so network latency never delays
/// hardware sampling.
public actor WeatherCollector: MetricCollector {
    public nonisolated let domain: MetricDomain = .weather
    public nonisolated var isSlow: Bool { true }
    public let service: WeatherService
    private var locations: [SavedLocation] = []
    private var forceNext = false
    private var restored = false

    public init(service: WeatherService) {
        self.service = service
    }

    public func setLocations(_ locations: [SavedLocation]) {
        if locations != self.locations { forceNext = true }
        self.locations = locations
    }

    public func requestForcedRefresh() { forceNext = true }
    public func resetBaseline() {}

    public func collect(at instant: SampleInstant) async -> DomainSample? {
        if !restored {
            restored = true
            _ = await service.restoreFromCache()
        }
        guard !locations.isEmpty else { return .weather(await service.snapshot()) }
        let force = forceNext
        forceNext = false
        return .weather(await service.refresh(locations: locations, force: force, now: instant.wall))
    }
}
