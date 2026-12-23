import Foundation

/// Latest state of every domain, from which rule values are resolved.
public struct RuleContext: Sendable {
    public var cpu: CPUSnapshot?
    public var gpu: GPUSnapshot?
    public var memory: MemorySnapshot?
    public var disks: DiskSnapshot?
    public var diskHealth: DiskHealthSnapshot?
    public var network: NetworkSnapshot?
    public var latency: LatencySnapshot?
    public var publicIP: PublicIPSnapshot?
    public var wifi: WiFiSnapshot?
    public var sensors: SensorSnapshot?
    public var power: PowerSnapshot?
    public var weather: WeatherSnapshot?

    public init() {}

    public mutating func apply(_ sample: DomainSample) {
        switch sample {
        case .cpu(let s): cpu = s
        case .gpu(let s): gpu = s
        case .memory(let s): memory = s
        case .disks(let s): disks = s
        case .diskHealth(let s): diskHealth = s
        case .network(let s): network = s
        case .latency(let s): latency = s
        case .publicIP(let s): publicIP = s
        case .wifi(let s): wifi = s
        case .sensors(let s): sensors = s
        case .power(let s): power = s
        case .weather(let s): weather = s
        case .processes, .accessories: break
        }
    }

    /// Resolves a metric to a comparable value in the editor's units.
    public func value(for metric: RuleMetric, now: Date) -> RuleValue {
        func num(_ v: Double?) -> RuleValue { v.map { $0.isFinite ? .number($0) : .unavailable } ?? .unavailable }
        let gb = 1_000_000_000.0
        switch metric {
        case .cpuUsage: return num(cpu.map { $0.total * 100 })
        case .loadAverage: return num(cpu?.loadAverage.first)
        case .gpuUsage: return num(gpu?.primary?.utilization.value.map { $0 * 100 })
        case .memoryPressure: return memory.map { .text($0.pressure.rawValue) } ?? .unavailable
        case .memoryUsed: return num(memory.map { $0.usedFraction * 100 })
        case .memoryFree: return num(memory.map { Double($0.available) / gb })
        case .swapUsed: return num(memory.map { Double($0.swapUsed) / gb })
        case .diskFreePercent(let id):
            return num(disks?.volumes.first { $0.id == id }.map { $0.freeFraction * 100 })
        case .diskFreeBytes(let id):
            return num(disks?.volumes.first { $0.id == id }.map { Double($0.free) / gb })
        case .diskHealth(let bsd):
            return diskHealth?.disks.first { $0.bsdName == bsd }.map { .text($0.status.rawValue) } ?? .unavailable
        case .diskTemperature(let bsd):
            return num(diskHealth?.disks.first { $0.bsdName == bsd }?.temperatureCelsius)
        case .reachability: return network.map { .text($0.reachability.rawValue) } ?? .unavailable
        case .latency(let target):
            guard let result = latency?.results.first(where: { $0.target == target }) else { return .unavailable }
            return num(result.roundTripMs)
        case .primaryInterface: return network.map { .text($0.primaryInterface ?? "none") } ?? .unavailable
        case .wifiNetwork:
            guard let wifi else { return .unavailable }
            if let ssid = wifi.ssid.value { return .text(ssid) }
            if case .restricted = wifi.ssid.availability { return .unavailable }
            return .text("none")
        case .vpnActive: return network.map { .text($0.isVPNActive ? "on" : "off") } ?? .unavailable
        case .localIPAddress:
            guard let network else { return .unavailable }
            let address = network.primary?.addresses.first { $0.family == .v4 && !$0.isLinkLocal }?.address
            return .text(address ?? "none")
        case .publicIPAddress:
            guard let ip = publicIP?.ipv4 ?? publicIP?.ipv6 else { return .unavailable }
            return .text(ip)
        case .socTemperature: return num(sensors?.socHotspot.value)
        case .sensor(let id): return num(sensors?.readings.first { $0.id == id }?.value)
        case .fanSpeed(let fanID): return num(sensors?.fans.first { $0.id == fanID }?.rpm)
        case .systemPower: return num(sensors?.systemPowerWatts.value ?? power?.systemPowerWatts.value)
        case .batteryPercent: return num(power?.battery.map { $0.percentage * 100 })
        case .chargeState: return power.map { .text($0.chargeState.rawValue) } ?? .unavailable
        case .powerSource: return power.map { .text($0.source.rawValue) } ?? .unavailable
        case .batteryHealth: return num(power?.battery?.healthFraction.map { min(1, $0) * 100 })
        case .batteryTimeRemaining: return num(power?.battery?.timeToEmpty.map { $0 / 60 })
        case .weatherTemperature(let id): return num(weather?.reports[id]?.current.temperature)
        case .weatherCondition(let id):
            return weather?.reports[id].map { .text($0.current.condition.rawValue) } ?? .unavailable
        case .severeWeatherAlert(let id):
            guard let report = weather?.reports[id] else { return .unavailable }
            let order: [WeatherAlert.Severity] = [.extreme, .severe, .moderate, .minor, .unknown]
            let worst = order.first { level in report.alerts.contains { $0.severity == level } }
            return .text(worst.map { $0 == .unknown ? "minor" : $0.rawValue } ?? "none")
        case .daylightSavingChange(let zoneID):
            guard let zone = TimeZone(identifier: zoneID),
                  let next = zone.nextDaylightSavingTimeTransition(after: now) else { return .unavailable }
            return .number(next.timeIntervalSince(now) / 86_400)
        }
    }

    public var isOnBattery: Bool? { power.map { $0.source == .battery } }
}

/// Deterministic rule evaluation with duration, hysteresis, cooldown, schedules,
/// recovery, per-rule deduplication and a global notification budget.
public struct RuleEngine: Sendable {
    public struct State: Sendable, Hashable {
        var conditionSince: Date?
        var isActive = false
        var lastFired: Date?
        var lastValue: RuleValue?
        var pendingChange: (from: RuleValue, to: RuleValue, since: Date)?

        public static func == (a: State, b: State) -> Bool {
            a.conditionSince == b.conditionSince && a.isActive == b.isActive && a.lastFired == b.lastFired && a.lastValue == b.lastValue
        }
        public func hash(into hasher: inout Hasher) { hasher.combine(isActive); hasher.combine(lastFired) }
    }

    public private(set) var states: [UUID: State] = [:]
    private var recentNotifications: [Date] = []
    public private(set) var suppressedCount = 0
    /// At most this many notifications per rolling minute across all rules.
    public var globalBudgetPerMinute = 6

    public init() {}

    public func status(for rule: Rule, context: RuleContext, now: Date) -> RuleStatus {
        let state = states[rule.id]
        return RuleStatus(isActive: state?.isActive ?? false, conditionSince: state?.conditionSince,
                          lastFired: state?.lastFired,
                          nextEligible: state?.lastFired.map { $0.addingTimeInterval(rule.cooldown) },
                          currentValue: context.value(for: rule.metric, now: now))
    }

    public mutating func reset(ruleID: UUID) { states[ruleID] = nil }
    public mutating func resetAll() { states.removeAll(); recentNotifications.removeAll() }

    /// Evaluates every enabled rule. Call once per context update.
    public mutating func evaluate(rules: [Rule], context: RuleContext, now: Date,
                                  calendar: Calendar = .current, format: (Rule, RuleValue) -> String = RuleEngine.defaultDescription) -> [RuleEvent] {
        var events: [RuleEvent] = []
        let live = Set(rules.map(\.id))
        states = states.filter { live.contains($0.key) }

        for rule in rules where rule.isEnabled {
            let value = context.value(for: rule.metric, now: now)
            var state = states[rule.id] ?? State()
            defer { states[rule.id] = state }

            let eligibleNow = rule.schedule.isActive(at: now, calendar: calendar) && Self.powerAllows(rule.powerConstraint, context: context)
            let cooledDown = state.lastFired.map { now.timeIntervalSince($0) >= rule.cooldown } ?? true

            if rule.comparison.isThreshold {
                guard let number = value.number else { continue }   // unavailable readings neither fire nor recover
                let t = rule.threshold
                let conditionHolds: Bool = switch rule.comparison {
                case .above: number > t
                case .below: number < t
                default: abs(number - t) < 0.0001
                }
                let recovered: Bool = switch rule.comparison {
                case .above: number <= t - rule.hysteresis
                case .below: number >= t + rule.hysteresis
                default: !conditionHolds
                }
                if state.isActive {
                    if recovered {
                        state.isActive = false
                        state.conditionSince = nil
                        if rule.notifyOnRecovery {
                            events.append(event(rule, .recovered, value, now, format))
                        }
                    }
                } else if conditionHolds {
                    let since = state.conditionSince ?? now
                    state.conditionSince = since
                    if now.timeIntervalSince(since) >= rule.duration, eligibleNow, cooledDown {
                        state.isActive = true
                        state.lastFired = now
                        events.append(event(rule, .fired, value, now, format))
                    }
                } else {
                    state.conditionSince = nil
                }
                state.lastValue = value
                continue
            }

            // Change and availability rules.
            guard let previous = state.lastValue else {
                state.lastValue = value   // first observation is a baseline, never a change
                if rule.comparison == .becomesUnavailable, !value.isAvailable { state.isActive = true }
                continue
            }
            if value != previous {
                if state.pendingChange?.to != value {
                    state.pendingChange = (previous, value, now)
                }
            }
            if let pending = state.pendingChange {
                if value != pending.to {
                    state.pendingChange = nil         // flapped back before the duration elapsed
                } else if now.timeIntervalSince(pending.since) >= rule.duration {
                    state.pendingChange = nil
                    let matches = Self.changeMatches(rule, from: pending.from, to: pending.to)
                    let isRecovery = Self.isRecovery(rule, from: pending.from, to: pending.to)
                    if matches {
                        if eligibleNow && cooledDown && !state.isActive {
                            state.lastFired = now
                            events.append(event(rule, .fired, pending.to, now, format))
                        }
                        state.isActive = rule.comparison != .changes
                    } else if isRecovery && state.isActive {
                        state.isActive = false
                        if rule.notifyOnRecovery { events.append(event(rule, .recovered, pending.to, now, format)) }
                    }
                    state.lastValue = pending.to
                }
            } else {
                state.lastValue = value
            }
        }
        return applyBudget(events, now: now)
    }

    static func changeMatches(_ rule: Rule, from: RuleValue, to: RuleValue) -> Bool {
        let target = rule.targetText.lowercased()
        switch rule.comparison {
        case .changesTo: return to.text?.lowercased() == target
        case .changesFrom: return from.text?.lowercased() == target && to.text?.lowercased() != target
        case .changes: return from.isAvailable && to.isAvailable && from != to
        case .becomesUnavailable: return from.isAvailable && !to.isAvailable
        default: return false
        }
    }

    static func isRecovery(_ rule: Rule, from: RuleValue, to: RuleValue) -> Bool {
        let target = rule.targetText.lowercased()
        switch rule.comparison {
        case .changesTo: return from.text?.lowercased() == target && to.text?.lowercased() != target
        case .changesFrom: return to.text?.lowercased() == target
        case .becomesUnavailable: return !from.isAvailable && to.isAvailable
        default: return false
        }
    }

    static func powerAllows(_ constraint: PowerConstraint, context: RuleContext) -> Bool {
        switch constraint {
        case .any: true
        case .onBattery: context.isOnBattery == true
        case .onPower: context.isOnBattery == false
        }
    }

    private func event(_ rule: Rule, _ kind: RuleEvent.Kind, _ value: RuleValue, _ now: Date,
                       _ format: (Rule, RuleValue) -> String) -> RuleEvent {
        let description = format(rule, value)
        let message: String = switch kind {
        case .fired: description
        case .recovered: String(localized: "Back to normal: \(description)")
        case .test: String(localized: "Test notification: \(description)")
        }
        return RuleEvent(ruleID: rule.id, ruleName: rule.name, kind: kind, message: message, severity: rule.severity,
                         soundName: kind == .recovered ? nil : rule.soundName, date: now)
    }

    /// Drops notifications beyond the global per-minute budget and duplicates of the same
    /// rule and kind within the same evaluation.
    private mutating func applyBudget(_ events: [RuleEvent], now: Date) -> [RuleEvent] {
        recentNotifications.removeAll { now.timeIntervalSince($0) > 60 }
        var seen = Set<String>()
        var accepted: [RuleEvent] = []
        for event in events {
            let key = "\(event.ruleID)-\(event.kind.rawValue)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            if recentNotifications.count >= globalBudgetPerMinute {
                suppressedCount += 1
                continue
            }
            recentNotifications.append(now)
            accepted.append(event)
        }
        return accepted
    }

    public func testEvent(for rule: Rule, context: RuleContext, now: Date,
                          format: (Rule, RuleValue) -> String = RuleEngine.defaultDescription) -> RuleEvent {
        event(rule, .test, context.value(for: rule.metric, now: now), now, format)
    }

    public static func defaultDescription(_ rule: Rule, _ value: RuleValue) -> String {
        let current: String
        switch value {
        case .number(let n):
            let unit = rule.metric.unitLabel
            current = n.formatted(.number.precision(.fractionLength(n < 10 ? 1 : 0))) + (unit.isEmpty ? "" : (unit == "%" || unit == "°C" ? unit : " \(unit)"))
        case .text(let t): current = RuleStateText.display(t)
        case .unavailable: current = String(localized: "unavailable")
        }
        return String(localized: "\(rule.metric.displayName) is \(current)")
    }
}

public enum RuleStateText {
    public static func display(_ raw: String) -> String {
        switch raw {
        case "normal": MemoryPressure.normal.displayName
        case "warning": MemoryPressure.warning.displayName
        case "critical": MemoryPressure.critical.displayName
        case "good": DiskHealthStatus.good.displayName
        case "attention": DiskHealthStatus.attention.displayName
        case "failing": DiskHealthStatus.failing.displayName
        case "online": Reachability.online.displayName
        case "offline": Reachability.offline.displayName
        case "constrained": Reachability.constrained.displayName
        case "on": String(localized: "On")
        case "off": String(localized: "Off")
        case "none": String(localized: "None")
        case "ac": PowerSourceKind.ac.displayName
        case "battery": PowerSourceKind.battery.displayName
        case "ups": PowerSourceKind.ups.displayName
        default:
            ChargeState(rawValue: raw)?.displayName
                ?? WeatherCondition(rawValue: raw)?.displayName
                ?? WeatherAlert.Severity(rawValue: raw)?.displayName
                ?? raw
        }
    }
}
