import Foundation
import Testing
@testable import StatDeckCore

/// A Wednesday at 12:00 UTC, used as the base time for every evaluation.
private let base = CoreFixtures.date(2026, 9, 30, 12)
private let utc = CoreFixtures.utcCalendar

private func t(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }

private func plain(_ rule: Rule, _ value: RuleValue) -> String { "\(rule.name): \(value)" }

private func cpuContext(_ percent: Double?) -> RuleContext {
    var context = RuleContext()
    context.cpu = percent.map { CoreFixtures.cpu(total: $0 / 100) }
    return context
}

private func reachabilityContext(_ state: Reachability?) -> RuleContext {
    var context = RuleContext()
    context.network = state.map { CoreFixtures.network(reachability: $0) }
    return context
}

private func cpuRule(above threshold: Double, duration: TimeInterval = 0, hysteresis: Double = 0, cooldown: TimeInterval = 0,
                     recovery: Bool = false, schedule: RuleSchedule = .always, power: PowerConstraint = .any) -> Rule {
    Rule(name: "Hot CPU", metric: .cpuUsage, comparison: .above, threshold: threshold, duration: duration,
         hysteresis: hysteresis, cooldown: cooldown, schedule: schedule, powerConstraint: power, notifyOnRecovery: recovery,
         createdAt: base)
}

private func networkRule(_ comparison: RuleComparison, target: String = "", duration: TimeInterval = 0,
                         recovery: Bool = false) -> Rule {
    Rule(name: "Internet", metric: .reachability, comparison: comparison, targetText: target, duration: duration,
         cooldown: 0, notifyOnRecovery: recovery, createdAt: base)
}

private extension RuleEngine {
    mutating func run(_ rules: [Rule], _ context: RuleContext, at date: Date) -> [RuleEvent] {
        evaluate(rules: rules, context: context, now: date, calendar: utc, format: plain)
    }
    mutating func run(_ rule: Rule, _ context: RuleContext, at date: Date) -> [RuleEvent] {
        run([rule], context, at: date)
    }
}

@Suite("Rule engine: thresholds")
struct RuleThresholdTests {
    @Test func doesNotFireBeforeTheDurationElapses() {
        var engine = RuleEngine()
        let rule = cpuRule(above: 80, duration: 30)
        #expect(engine.run(rule, cpuContext(90), at: t(0)).isEmpty)
        #expect(engine.run(rule, cpuContext(95), at: t(10)).isEmpty)
        #expect(engine.run(rule, cpuContext(92), at: t(29)).isEmpty)
        let fired = engine.run(rule, cpuContext(91), at: t(30))
        #expect(fired.count == 1)
        #expect(fired.first?.kind == .fired)
        #expect(fired.first?.ruleID == rule.id && fired.first?.date == t(30))
    }

    @Test func interruptionRestartsTheDuration() {
        var engine = RuleEngine()
        let rule = cpuRule(above: 80, duration: 30)
        _ = engine.run(rule, cpuContext(90), at: t(0))
        _ = engine.run(rule, cpuContext(50), at: t(20))
        _ = engine.run(rule, cpuContext(90), at: t(40))
        #expect(engine.run(rule, cpuContext(90), at: t(60)).isEmpty)
        #expect(engine.run(rule, cpuContext(90), at: t(70)).count == 1)
    }

    @Test func activeRuleDoesNotRepeat() {
        var engine = RuleEngine()
        let rule = cpuRule(above: 80, cooldown: 60)
        #expect(engine.run(rule, cpuContext(90), at: t(0)).count == 1)
        for s in stride(from: 5.0, through: 600, by: 5) {
            #expect(engine.run(rule, cpuContext(99), at: t(s)).isEmpty)
        }
        #expect(engine.status(for: rule, context: cpuContext(99), now: t(600)).isActive)
    }

    @Test func hysteresisDelaysRecovery() {
        var engine = RuleEngine()
        let rule = cpuRule(above: 80, hysteresis: 5, recovery: true)
        #expect(engine.run(rule, cpuContext(90), at: t(0)).count == 1)
        #expect(engine.run(rule, cpuContext(78), at: t(10)).isEmpty)       // below threshold, not below 75
        #expect(engine.run(rule, cpuContext(85), at: t(20)).isEmpty)       // still active, no re-fire
        let recovered = engine.run(rule, cpuContext(75), at: t(30))
        #expect(recovered.map(\.kind) == [.recovered])
        #expect(recovered.first?.soundName == nil)
        #expect(!engine.status(for: rule, context: cpuContext(75), now: t(30)).isActive)
    }

    @Test func recoveryIsSilentUnlessRequested() {
        var engine = RuleEngine()
        let rule = cpuRule(above: 80, recovery: false)
        _ = engine.run(rule, cpuContext(90), at: t(0))
        #expect(engine.run(rule, cpuContext(10), at: t(10)).isEmpty)
        #expect(!engine.status(for: rule, context: cpuContext(10), now: t(10)).isActive)
    }

    @Test func cooldownBlocksRefiringAfterRecovery() {
        var engine = RuleEngine()
        let rule = cpuRule(above: 80, cooldown: 600)
        #expect(engine.run(rule, cpuContext(90), at: t(0)).count == 1)
        _ = engine.run(rule, cpuContext(10), at: t(10))
        #expect(engine.run(rule, cpuContext(90), at: t(20)).isEmpty)
        #expect(engine.run(rule, cpuContext(90), at: t(599)).isEmpty)
        #expect(engine.run(rule, cpuContext(90), at: t(600)).count == 1)
        let status = engine.status(for: rule, context: cpuContext(90), now: t(600))
        #expect(status.lastFired == t(600))
        #expect(status.nextEligible == t(1_200))
    }

    @Test func belowAndEqualsComparisons() {
        var engine = RuleEngine()
        var battery = RuleContext()
        let low = Rule(name: "Low battery", metric: .batteryPercent, comparison: .below, threshold: 20, hysteresis: 5,
                       cooldown: 0, notifyOnRecovery: true, createdAt: base)
        battery.power = CoreFixtures.power(source: .battery, battery: CoreFixtures.battery(percentage: 0.19, state: .discharging))
        #expect(engine.run(low, battery, at: t(0)).count == 1)
        battery.power = CoreFixtures.power(source: .battery, battery: CoreFixtures.battery(percentage: 0.24, state: .discharging))
        #expect(engine.run(low, battery, at: t(10)).isEmpty)
        battery.power = CoreFixtures.power(source: .ac, battery: CoreFixtures.battery(percentage: 0.25, state: .charging))
        #expect(engine.run(low, battery, at: t(20)).map(\.kind) == [.recovered])

        var engine2 = RuleEngine()
        let equals = Rule(name: "Load 2", metric: .loadAverage, comparison: .equals, threshold: 2, cooldown: 0, createdAt: base)
        var context = RuleContext()
        context.cpu = CoreFixtures.cpu(total: 0.1, load1: 2.001)
        #expect(engine2.run(equals, context, at: t(0)).isEmpty)
        context.cpu = CoreFixtures.cpu(total: 0.1, load1: 2)
        #expect(engine2.run(equals, context, at: t(1)).count == 1)
    }

    @Test func unavailableValuesNeitherFireNorRecover() {
        var engine = RuleEngine()
        let rule = cpuRule(above: 80, duration: 20, recovery: true)
        #expect(engine.run(rule, cpuContext(nil), at: t(0)).isEmpty)
        #expect(engine.run(rule, cpuContext(90), at: t(10)).isEmpty)
        // A missing reading keeps the pending duration; it neither fires nor resets.
        #expect(engine.run(rule, cpuContext(nil), at: t(35)).isEmpty)
        #expect(engine.run(rule, cpuContext(90), at: t(36)).count == 1)
        // Losing the reading while active is not a recovery.
        #expect(engine.run(rule, cpuContext(nil), at: t(40)).isEmpty)
        #expect(engine.status(for: rule, context: cpuContext(nil), now: t(40)).isActive)
        #expect(engine.run(rule, cpuContext(10), at: t(50)).map(\.kind) == [.recovered])
    }

    @Test func disabledAndDeletedRules() {
        var engine = RuleEngine()
        var rule = cpuRule(above: 80)
        rule.isEnabled = false
        #expect(engine.run(rule, cpuContext(99), at: t(0)).isEmpty)
        rule.isEnabled = true
        #expect(engine.run(rule, cpuContext(99), at: t(1)).count == 1)
        #expect(engine.states[rule.id] != nil)
        _ = engine.run([], cpuContext(99), at: t(2))
        #expect(engine.states[rule.id] == nil)
    }

    @Test func resetForgetsRuleState() {
        var engine = RuleEngine()
        let rule = cpuRule(above: 80, cooldown: 3_600)
        _ = engine.run(rule, cpuContext(99), at: t(0))
        engine.reset(ruleID: rule.id)
        #expect(engine.run(rule, cpuContext(99), at: t(1)).count == 1)
        engine.resetAll()
        #expect(engine.states.isEmpty)
    }
}

@Suite("Rule engine: schedules and power")
struct RuleScheduleTests {
    private func minuteOfDay(_ hour: Int, _ minute: Int = 0) -> Date { CoreFixtures.date(2026, 9, 30, hour, minute) }

    @Test func windowWithinADay() {
        let office = RuleSchedule(startMinute: 9 * 60, endMinute: 17 * 60)
        #expect(!office.isActive(at: minuteOfDay(8, 59), calendar: utc))
        #expect(office.isActive(at: minuteOfDay(9), calendar: utc))
        #expect(office.isActive(at: minuteOfDay(16, 59), calendar: utc))
        #expect(!office.isActive(at: minuteOfDay(17), calendar: utc))
    }

    @Test func windowWrappingPastMidnight() {
        let night = RuleSchedule(startMinute: 22 * 60, endMinute: 6 * 60)
        #expect(night.isActive(at: minuteOfDay(22), calendar: utc))
        #expect(night.isActive(at: minuteOfDay(23, 30), calendar: utc))
        #expect(night.isActive(at: minuteOfDay(0), calendar: utc))
        #expect(night.isActive(at: minuteOfDay(5, 59), calendar: utc))
        #expect(!night.isActive(at: minuteOfDay(6), calendar: utc))
        #expect(!night.isActive(at: minuteOfDay(12), calendar: utc))
        #expect(!night.isActive(at: minuteOfDay(21, 59), calendar: utc))
    }

    @Test func missingOrEmptyWindowMeansAlways() {
        #expect(RuleSchedule.always.isActive(at: minuteOfDay(3), calendar: utc))
        #expect(RuleSchedule(startMinute: 600, endMinute: 600).isActive(at: minuteOfDay(3), calendar: utc))
        #expect(RuleSchedule(startMinute: 600).isActive(at: minuteOfDay(3), calendar: utc))
    }

    @Test func weekdayFilter() {
        let date = minuteOfDay(12)
        let weekday = utc.component(.weekday, from: date)
        #expect(weekday == 4)   // 2026-09-30 is a Wednesday
        #expect(RuleSchedule(weekdays: [weekday]).isActive(at: date, calendar: utc))
        #expect(!RuleSchedule(weekdays: [1, 7]).isActive(at: date, calendar: utc))
        // Weekday and window combine.
        #expect(!RuleSchedule(weekdays: [weekday], startMinute: 0, endMinute: 60).isActive(at: date, calendar: utc))
    }

    @Test func weekdayIsEvaluatedInTheCalendarsTimeZone() {
        // 23:30 UTC on Wednesday is already Thursday in Tokyo.
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let date = minuteOfDay(23, 30)
        #expect(RuleSchedule(weekdays: [5]).isActive(at: date, calendar: tokyo))
        #expect(!RuleSchedule(weekdays: [5]).isActive(at: date, calendar: utc))
    }

    @Test func engineWaitsForTheScheduleWindow() {
        var engine = RuleEngine()
        let rule = cpuRule(above: 80, duration: 60, schedule: RuleSchedule(startMinute: 13 * 60, endMinute: 14 * 60))
        // 12:00–13:00 the condition holds but the rule is outside its window.
        for s in stride(from: 0.0, to: 3_600, by: 300) {
            #expect(engine.run(rule, cpuContext(95), at: t(s)).isEmpty)
        }
        // Entering the window fires immediately because the condition already held long enough.
        #expect(engine.run(rule, cpuContext(95), at: t(3_600)).count == 1)
    }

    @Test func powerConstraint() {
        var onBattery = cpuContext(95)
        onBattery.power = CoreFixtures.power(source: .battery)
        var onAC = cpuContext(95)
        onAC.power = CoreFixtures.power(source: .ac)
        let noPowerInfo = cpuContext(95)

        #expect(RuleEngine.powerAllows(.any, context: noPowerInfo))
        #expect(RuleEngine.powerAllows(.onBattery, context: onBattery))
        #expect(!RuleEngine.powerAllows(.onBattery, context: onAC))
        #expect(!RuleEngine.powerAllows(.onBattery, context: noPowerInfo))
        #expect(RuleEngine.powerAllows(.onPower, context: onAC))
        #expect(!RuleEngine.powerAllows(.onPower, context: onBattery))
        #expect(!RuleEngine.powerAllows(.onPower, context: noPowerInfo))

        var engine = RuleEngine()
        let rule = cpuRule(above: 80, power: .onBattery)
        #expect(engine.run(rule, onAC, at: t(0)).isEmpty)
        #expect(engine.run(rule, onBattery, at: t(10)).count == 1)
    }
}

@Suite("Rule engine: change rules")
struct RuleChangeTests {
    @Test func firstObservationIsABaseline() {
        var engine = RuleEngine()
        let rule = networkRule(.changesTo, target: "offline")
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(0)).isEmpty)
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(10)).isEmpty)
    }

    @Test func changesToFiresOnceAndRecovers() {
        var engine = RuleEngine()
        let rule = networkRule(.changesTo, target: "OFFLINE", recovery: true)   // matching ignores case
        _ = engine.run(rule, reachabilityContext(.online), at: t(0))
        let fired = engine.run(rule, reachabilityContext(.offline), at: t(10))
        #expect(fired.map(\.kind) == [.fired])
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(20)).isEmpty)
        #expect(engine.run(rule, reachabilityContext(.online), at: t(30)).map(\.kind) == [.recovered])
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(40)).map(\.kind) == [.fired])
    }

    @Test func changesToWithoutRecoveryNotification() {
        var engine = RuleEngine()
        let rule = networkRule(.changesTo, target: "offline")
        _ = engine.run(rule, reachabilityContext(.online), at: t(0))
        _ = engine.run(rule, reachabilityContext(.offline), at: t(10))
        #expect(engine.run(rule, reachabilityContext(.online), at: t(20)).isEmpty)
    }

    @Test func changesFrom() {
        var engine = RuleEngine()
        let rule = networkRule(.changesFrom, target: "online", recovery: true)
        _ = engine.run(rule, reachabilityContext(.online), at: t(0))
        #expect(engine.run(rule, reachabilityContext(.constrained), at: t(10)).map(\.kind) == [.fired])
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(20)).isEmpty)       // still away from "online"
        #expect(engine.run(rule, reachabilityContext(.online), at: t(30)).map(\.kind) == [.recovered])
    }

    @Test func anyChangeFiresEachTime() {
        var engine = RuleEngine()
        let rule = networkRule(.changes)
        _ = engine.run(rule, reachabilityContext(.online), at: t(0))
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(10)).count == 1)
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(20)).isEmpty)
        #expect(engine.run(rule, reachabilityContext(.online), at: t(30)).count == 1)
        // Going unavailable is not a "change" between two known states.
        #expect(engine.run(rule, reachabilityContext(nil), at: t(40)).isEmpty)
    }

    @Test func becomesUnavailable() {
        var engine = RuleEngine()
        let rule = networkRule(.becomesUnavailable, recovery: true)
        _ = engine.run(rule, reachabilityContext(.online), at: t(0))
        #expect(engine.run(rule, reachabilityContext(nil), at: t(10)).map(\.kind) == [.fired])
        #expect(engine.run(rule, reachabilityContext(nil), at: t(20)).isEmpty)
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(30)).map(\.kind) == [.recovered])
    }

    @Test func becomesUnavailableStartingUnavailableDoesNotFire() {
        var engine = RuleEngine()
        let rule = networkRule(.becomesUnavailable, recovery: true)
        #expect(engine.run(rule, reachabilityContext(nil), at: t(0)).isEmpty)
        #expect(engine.status(for: rule, context: RuleContext(), now: t(0)).isActive)
        #expect(engine.run(rule, reachabilityContext(.online), at: t(10)).map(\.kind) == [.recovered])
    }

    @Test func debounceWaitsForTheDuration() {
        var engine = RuleEngine()
        let rule = networkRule(.changesTo, target: "offline", duration: 30)
        _ = engine.run(rule, reachabilityContext(.online), at: t(0))
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(10)).isEmpty)
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(30)).isEmpty)
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(40)).count == 1)
    }

    @Test func flappingCancelsThePendingChange() {
        var engine = RuleEngine()
        let rule = networkRule(.changesTo, target: "offline", duration: 30)
        _ = engine.run(rule, reachabilityContext(.online), at: t(0))
        _ = engine.run(rule, reachabilityContext(.offline), at: t(10))
        _ = engine.run(rule, reachabilityContext(.online), at: t(20))        // flapped back
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(45)).isEmpty)   // restarts the clock
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(70)).isEmpty)
        #expect(engine.run(rule, reachabilityContext(.offline), at: t(75)).count == 1)
    }

    @Test func textMetricsResolveFromSnapshots() {
        var context = RuleContext()
        context.memory = CoreFixtures.memory(pressure: .warning)
        context.power = CoreFixtures.power(source: .battery, battery: CoreFixtures.battery(percentage: 0.5, state: .discharging))
        context.network = CoreFixtures.network(
            interfaces: [CoreFixtures.interface("en0", kind: .wifi, primary: true, addresses: [
                IPAddressInfo(address: "fe80::1", family: .v6, prefixLength: 64, isLinkLocal: true),
                IPAddressInfo(address: "192.168.1.20", family: .v4, prefixLength: 24, isLinkLocal: false),
            ])], primary: "en0", vpn: true)
        let now = t(0)
        #expect(context.value(for: .memoryPressure, now: now) == .text("warning"))
        #expect(context.value(for: .chargeState, now: now) == .text("discharging"))
        #expect(context.value(for: .powerSource, now: now) == .text("battery"))
        #expect(context.value(for: .vpnActive, now: now) == .text("on"))
        #expect(context.value(for: .primaryInterface, now: now) == .text("en0"))
        #expect(context.value(for: .localIPAddress, now: now) == .text("192.168.1.20"))
        #expect(context.value(for: .publicIPAddress, now: now) == .unavailable)

        context.wifi = WiFiSnapshot(interfaceName: "en0", isPoweredOn: true, ssid: .restricted("Location off"),
                                    bssid: .restricted("Location off"), rssi: -60, noise: -90, channel: 36, channelBand: "5 GHz",
                                    channelWidth: nil, phyMode: nil, transmitRateMbps: nil, security: nil, countryCode: nil)
        #expect(context.value(for: .wifiNetwork, now: now) == .unavailable)
        context.wifi?.ssid = .unavailable("Not associated")
        #expect(context.value(for: .wifiNetwork, now: now) == .text("none"))
        context.wifi?.ssid = Measured("Cafe")
        #expect(context.value(for: .wifiNetwork, now: now) == .text("Cafe"))
    }

    @Test func numericMetricsUseEditorUnits() {
        var context = RuleContext()
        context.memory = CoreFixtures.memory(physical: 16_000_000_000, app: 4_000_000_000, wired: 2_000_000_000,
                                             compressed: 2_000_000_000, swapUsed: 1_500_000_000)
        context.power = CoreFixtures.power(source: .battery,
                                           battery: CoreFixtures.battery(percentage: 0.25, state: .discharging, timeToEmpty: 5_400,
                                                                         design: 5_000, full: 5_200))
        let now = t(0)
        #expect(context.value(for: .memoryUsed, now: now) == .number(50))
        #expect(context.value(for: .memoryFree, now: now) == .number(8))
        #expect(context.value(for: .swapUsed, now: now) == .number(1.5))
        #expect(context.value(for: .batteryPercent, now: now) == .number(25))
        #expect(context.value(for: .batteryTimeRemaining, now: now) == .number(90))
        #expect(context.value(for: .batteryHealth, now: now) == .number(100))   // capped
        #expect(RuleValue.number(2.5).text == "2.5")
        #expect(RuleValue.unavailable.text == nil && !RuleValue.unavailable.isAvailable)
    }
}

@Suite("Rule engine: budget, tests and time")
struct RuleBudgetTests {
    @Test func globalBudgetSuppressesExcessNotifications() {
        var engine = RuleEngine()
        let rules = (0..<10).map { i in
            Rule(name: "Rule \(i)", metric: .cpuUsage, comparison: .above, threshold: Double(i), cooldown: 0, createdAt: base)
        }
        let first = engine.run(rules, cpuContext(99), at: t(0))
        #expect(first.count == engine.globalBudgetPerMinute)
        #expect(engine.suppressedCount == 10 - engine.globalBudgetPerMinute)
        // Suppressed rules are still active, so they do not burst out later.
        #expect(engine.run(rules, cpuContext(99), at: t(30)).isEmpty)

        // After the rolling minute, recoveries and new firings are allowed again.
        _ = engine.run(rules, cpuContext(0), at: t(61))
        let again = engine.run(rules, cpuContext(99), at: t(130))
        #expect(again.count == engine.globalBudgetPerMinute)
    }

    @Test func budgetIsConfigurable() {
        var engine = RuleEngine()
        engine.globalBudgetPerMinute = 1
        let rules = (0..<3).map { Rule(name: "R\($0)", metric: .cpuUsage, comparison: .above, threshold: 1, cooldown: 0, createdAt: base) }
        #expect(engine.run(rules, cpuContext(50), at: t(0)).count == 1)
        #expect(engine.suppressedCount == 2)
    }

    @Test func testEventUsesTheCurrentValueWithoutChangingState() {
        let engine = RuleEngine()
        var rule = cpuRule(above: 80)
        rule.soundName = "Glass"
        rule.severity = .persistent
        let event = engine.testEvent(for: rule, context: cpuContext(42), now: t(5), format: plain)
        #expect(event.kind == .test)
        #expect(event.message.hasPrefix("Test notification: "))
        #expect(event.message.contains("Hot CPU"))
        #expect(event.soundName == "Glass" && event.severity == .persistent && event.date == t(5))
        #expect(engine.states.isEmpty)
    }

    @Test func defaultDescriptionMentionsTheMetricAndValue() {
        let rule = cpuRule(above: 80)
        let text = RuleEngine.defaultDescription(rule, .number(93))
        #expect(text.contains(RuleMetric.cpuUsage.displayName))
        #expect(text.contains("%"))
        #expect(RuleEngine.defaultDescription(networkRule(.changes), .text("offline")).contains(Reachability.offline.displayName))
        #expect(RuleEngine.defaultDescription(rule, .unavailable).contains("unavailable"))
    }

    @Test func daylightSavingCountdown() throws {
        // New York leaves daylight saving time at 2026-11-01 02:00 EDT = 06:00 UTC.
        let context = RuleContext()
        let now = CoreFixtures.date(2026, 10, 25, 12)
        let days = try #require(context.value(for: .daylightSavingChange(timeZoneID: "America/New_York"), now: now).number)
        #expect(abs(days - 6.75) < 1e-9)

        var engine = RuleEngine()
        let rule = Rule(name: "Clocks change", metric: .daylightSavingChange(timeZoneID: "America/New_York"), comparison: .below,
                        threshold: 7, cooldown: 0, createdAt: base)
        let weekBefore = CoreFixtures.date(2026, 10, 24, 12)   // 7.75 days out
        #expect(engine.evaluate(rules: [rule], context: context, now: weekBefore, calendar: utc, format: plain).isEmpty)
        #expect(engine.evaluate(rules: [rule], context: context, now: now, calendar: utc, format: plain).count == 1)

        // Zones without daylight saving time, and unknown zones, are unavailable.
        #expect(context.value(for: .daylightSavingChange(timeZoneID: "Asia/Tokyo"), now: now) == .unavailable)
        #expect(context.value(for: .daylightSavingChange(timeZoneID: "Mars/Olympus_Mons"), now: now) == .unavailable)
    }
}

@Suite("Rule validation")
struct RuleValidationTests {
    @Test func validRuleHasNoErrors() {
        #expect(cpuRule(above: 80).validationErrors.isEmpty)
        #expect(networkRule(.changesTo, target: "offline").validationErrors.isEmpty)
    }

    @Test func invalidRulesReportEachProblem() {
        #expect(Rule(name: "  ", metric: .cpuUsage, comparison: .above).validationErrors.count == 1)
        #expect(Rule(name: "x", metric: .reachability, comparison: .above).validationErrors.count == 1)
        #expect(Rule(name: "x", metric: .reachability, comparison: .changesTo).validationErrors.count == 1)
        #expect(Rule(name: "x", metric: .cpuUsage, comparison: .above, threshold: .nan).validationErrors.count == 1)
        #expect(Rule(name: "x", metric: .cpuUsage, comparison: .above, duration: 86_401).validationErrors.count == 1)
        #expect(Rule(name: "x", metric: .cpuUsage, comparison: .above, cooldown: 8 * 86_400).validationErrors.count == 1)
        #expect(Rule(name: "", metric: .reachability, comparison: .below, threshold: .infinity).validationErrors.count == 3)
    }

    @Test func initialiserClampsNegativeTimings() {
        let rule = Rule(name: "x", metric: .cpuUsage, comparison: .above, duration: -5, hysteresis: -1, cooldown: -10)
        #expect(rule.duration == 0 && rule.hysteresis == 0 && rule.cooldown == 0)
    }

    @Test func comparisonOptionsMatchMetricKind() {
        #expect(RuleComparison.options(numeric: true).allSatisfy { $0.isThreshold || $0 == .becomesUnavailable })
        #expect(RuleComparison.options(numeric: false).allSatisfy { !$0.isThreshold })
        #expect(RuleMetric.cpuUsage.isNumeric && !RuleMetric.reachability.isNumeric)
        #expect(RuleMetric.daylightSavingChange(timeZoneID: "UTC").requiredDomain == nil)
        #expect(RuleMetric.publicIPAddress.requiredDomain == .publicIP)
    }

    @Test func rulesRoundTripThroughCodable() throws {
        let rules = [cpuRule(above: 80, schedule: RuleSchedule(weekdays: [2, 3], startMinute: 60, endMinute: 120)),
                     Rule(name: "DST", metric: .daylightSavingChange(timeZoneID: "Europe/Berlin"), comparison: .below,
                          threshold: 3, createdAt: base),
                     Rule(name: "Disk", metric: .diskFreeBytes(volumeID: "ABC"), comparison: .below, threshold: 10, createdAt: base)]
        let decoded = try JSONDecoder().decode([Rule].self, from: JSONEncoder().encode(rules))
        #expect(decoded == rules)
    }
}
