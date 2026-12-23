import Foundation

/// Coordinates the forecast provider, the optional alert provider and the disk cache.
///
/// Politeness rules: locations are fetched one at a time, each at most once per
/// `minimumRefreshInterval` (unless forced), and nothing is requested while a
/// rate-limit back-off from the provider is active — not even a forced refresh.
public actor WeatherService {
    public static let noAlertCoverageMessage =
        "Severe-weather alerts are not available for this region from the current providers."

    private let provider: any WeatherProvider
    private let alertProvider: (any WeatherAlertProvider)?
    private let cache: WeatherCache
    public nonisolated let minimumRefreshInterval: TimeInterval

    private var reports: [UUID: WeatherReport] = [:]
    private var states: [UUID: WeatherFetchState] = [:]
    private var lastAttempt: [UUID: Date] = [:]
    private var rateLimitedUntil: Date?
    private var didRestoreCache = false
    private var inFlight: (token: UUID, task: Task<WeatherSnapshot, Never>)?

    public init(provider: any WeatherProvider, alerts: (any WeatherAlertProvider)?, cache: WeatherCache,
                minimumRefreshInterval: TimeInterval = 900) {
        self.provider = provider
        self.alertProvider = alerts
        self.cache = cache
        self.minimumRefreshInterval = minimumRefreshInterval
    }

    public func snapshot() -> WeatherSnapshot {
        WeatherSnapshot(reports: reports, states: states, providerName: provider.name)
    }

    /// Loads cached reports from disk (once). `refresh` does this automatically; call it at launch
    /// to show the last known weather before the first network refresh.
    @discardableResult
    public func restoreFromCache() async -> WeatherSnapshot {
        await restoreIfNeeded()
        return snapshot()
    }

    /// The instant until which no requests will be made, if the provider asked us to back off.
    public func rateLimitBackoff(now: Date) -> Date? {
        guard let until = rateLimitedUntil, until > now else { return nil }
        return until
    }

    /// Refreshes the given locations (the full current list; reports for any other location are dropped).
    /// Overlapping calls are serialized so the same location is never fetched twice concurrently.
    public func refresh(locations: [SavedLocation], force: Bool, now: Date) async -> WeatherSnapshot {
        // The running task clears `inFlight` itself before finishing, so each wake-up sees either
        // nil or a newer refresh and this loop cannot spin on a completed task.
        while let running = inFlight {
            _ = await running.task.value
        }
        let token = UUID()
        // The task cannot start before this method suspends, so `inFlight` is set before it runs.
        let task = Task { await self.runRefresh(token: token, locations: locations, force: force, now: now) }
        inFlight = (token, task)
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func runRefresh(token: UUID, locations: [SavedLocation], force: Bool, now: Date) async -> WeatherSnapshot {
        let result = await performRefresh(locations: locations, force: force, now: now)
        if inFlight?.token == token { inFlight = nil }
        return result
    }

    public func clearCache() async {
        await cache.clear()
        reports = [:]
        states = [:]
        lastAttempt = [:]
        didRestoreCache = true
    }

    // MARK: - Internals

    private func restoreIfNeeded() async {
        guard !didRestoreCache else { return }
        didRestoreCache = true
        let cached = await cache.load()
        for (id, report) in cached where reports[id] == nil {
            reports[id] = report
        }
    }

    private func performRefresh(locations: [SavedLocation], force: Bool, now: Date) async -> WeatherSnapshot {
        await restoreIfNeeded()

        // (e) Forget locations the user removed.
        let wanted = Set(locations.map(\.id))
        for id in Array(reports.keys) where !wanted.contains(id) {
            reports[id] = nil
            await cache.remove(locationID: id)
        }
        states = states.filter { wanted.contains($0.key) }
        lastAttempt = lastAttempt.filter { wanted.contains($0.key) }

        // (b) Honour an active back-off, even when forced.
        if let until = rateLimitedUntil {
            if now < until {
                for location in locations { states[location.id] = .rateLimited(retryAfter: until) }
                return snapshot()
            }
            rateLimitedUntil = nil
            for location in locations where states[location.id].isRateLimited {
                states[location.id] = reports[location.id] == nil ? .idle : .loaded
            }
        }

        // (c) Sequential, one location at a time.
        for (index, location) in locations.enumerated() {
            if Task.isCancelled { break }
            // (a) Throttle.
            if !force, let last = lastAttempt[location.id] ?? reports[location.id]?.fetchedAt,
               now.timeIntervalSince(last) < minimumRefreshInterval {
                if states[location.id] == nil { states[location.id] = reports[location.id] == nil ? .idle : .loaded }
                continue
            }

            states[location.id] = .loading
            lastAttempt[location.id] = now
            do {
                var report = try await provider.fetchReport(for: location, now: now)
                report.locationID = location.id
                let (alerts, coverage) = await fetchAlerts(for: location)
                report.alerts = alerts
                report.alertCoverage = coverage
                reports[location.id] = report
                states[location.id] = .loaded
                await cache.store(report)
            } catch let WeatherError.rateLimited(retryAfter) {
                let until = retryAfter ?? now.addingTimeInterval(WeatherHTTP.defaultRateLimitBackoff)
                rateLimitedUntil = until
                lastAttempt[location.id] = nil   // the back-off, not the throttle, governs the retry
                for remaining in locations[index...] { states[remaining.id] = .rateLimited(retryAfter: until) }
                break
            } catch is CancellationError {
                states[location.id] = reports[location.id] == nil ? .idle : .loaded
                lastAttempt[location.id] = nil
                break
            } catch let error as WeatherError {
                // (d) Keep the last good report; surface the failure.
                if case .notConfigured(let message) = error {
                    states[location.id] = .notConfigured(message)
                } else {
                    states[location.id] = .failed(error.message)
                }
            } catch {
                states[location.id] = .failed(error.localizedDescription)
            }
        }
        return snapshot()
    }

    /// (f) Alert failures never fail the report.
    private func fetchAlerts(for location: SavedLocation) async -> ([WeatherAlert], String) {
        guard let alertProvider else { return ([], Self.noAlertCoverageMessage) }
        do {
            guard let alerts = try await alertProvider.alerts(for: location) else {
                return ([], Self.noAlertCoverageMessage)
            }
            return (alerts, alertProvider.sourceName)
        } catch {
            let detail = (error as? WeatherError)?.message ?? error.localizedDescription
            return ([], "\(alertProvider.sourceName): alerts could not be loaded. \(detail)")
        }
    }
}

private extension Optional where Wrapped == WeatherFetchState {
    var isRateLimited: Bool {
        if case .rateLimited = self { return true }
        return false
    }
}
