import Foundation
import Testing
@testable import StatDeckCore

@Suite("Sampling plan")
struct SamplingPlanTests {
    private func plan(_ domains: [MetricDomain: DomainSchedule]? = nil) -> SamplingPlan {
        SamplingPlan(schedules: domains ?? [
            .cpu: DomainSchedule(enabled: true, backgroundInterval: 2, visibleInterval: 1),
            .memory: DomainSchedule(enabled: true, backgroundInterval: 2, visibleInterval: 1),
            .sensors: DomainSchedule(enabled: true, backgroundInterval: 3, visibleInterval: 2),
            .diskHealth: DomainSchedule(enabled: true, backgroundInterval: 60, visibleInterval: 30),
            .weather: DomainSchedule(enabled: false, backgroundInterval: 1_800, visibleInterval: 900),
        ])
    }

    @Test func everyEnabledDomainIsDueOnTheFirstTick() {
        var p = plan()
        #expect(Set(p.takeDue(now: 100)) == [.cpu, .memory, .sensors, .diskHealth])
    }

    @Test func nextDueTimesAlignToWholeMultiplesOfTheInterval() {
        var p = plan()
        _ = p.takeDue(now: 100.3)
        #expect(p.nextDue[.cpu] == 102)
        #expect(p.nextDue[.sensors] == 102)
        // Never closer than half an interval: 120 would be only 19.7 s away.
        #expect(abs(p.nextDue[.diskHealth]! - 130.3) < 1e-9)
        #expect(p.takeDue(now: 101).isEmpty)
        #expect(Set(p.takeDue(now: 102)) == [.cpu, .memory, .sensors])
        // Sensors (every 3 s) land on the CPU's 2 s grid so they share its wake-up: 106, not 105.
        #expect(p.nextDue[.cpu] == 104 && p.nextDue[.sensors] == 106)
    }

    @Test func domainsWithTheSameCadenceCoalesce() {
        var p = plan([.cpu: DomainSchedule(enabled: true, backgroundInterval: 2, visibleInterval: 1)])
        _ = p.takeDue(now: 100)
        // Memory is enabled later, at an odd moment; it joins the CPU's tick grid.
        p.schedules[.memory] = DomainSchedule(enabled: true, backgroundInterval: 2, visibleInterval: 1)
        #expect(p.takeDue(now: 100.8) == [.memory])
        #expect(p.nextDue[.memory] == p.nextDue[.cpu])
        #expect(p.takeDue(now: 102) == [.cpu, .memory])

        // Enabled too close to the next grid point, it waits half an interval, then joins.
        p.schedules[.sensors] = DomainSchedule(enabled: true, backgroundInterval: 2, visibleInterval: 1)
        #expect(p.takeDue(now: 103.2) == [.sensors])
        #expect(p.takeDue(now: 104) == [.cpu, .memory])
        #expect(p.takeDue(now: 104.2) == [.sensors])
        #expect(p.nextDue[.sensors] == p.nextDue[.cpu])
        #expect(p.takeDue(now: 106) == [.cpu, .memory, .sensors])
    }

    @Test func slightlyEarlyWakeupsStillCount() {
        var p = plan([.cpu: DomainSchedule(enabled: true, backgroundInterval: 2, visibleInterval: 1)])
        _ = p.takeDue(now: 100)
        #expect(p.takeDue(now: 101.9).isEmpty)
        #expect(p.takeDue(now: 101.96) == [.cpu])
    }

    @Test func lateTickNeverSchedulesTheNextOneTooSoon() {
        var p = plan([.cpu: DomainSchedule(enabled: true, backgroundInterval: 2, visibleInterval: 1)])
        _ = p.takeDue(now: 100)
        _ = p.takeDue(now: 103.9)                 // very late tick
        #expect(abs(p.nextDue[.cpu]! - 104.9) < 1e-9)   // at least half an interval away, not 104
    }

    @Test func visibleDomainsSampleFasterButNeverBelowTheMinimum() {
        var p = plan()
        #expect(p.interval(for: .cpu) == 2)
        p.visible = [.cpu, .diskHealth]
        #expect(p.interval(for: .cpu) == 1)
        #expect(p.interval(for: .diskHealth) == 30)
        p.schedules[.cpu]?.visibleInterval = 0.1
        #expect(p.interval(for: .cpu) == MetricDomain.cpu.minimumInterval)
        p.schedules[.diskHealth]?.backgroundInterval = 1
        p.visible = []
        #expect(p.interval(for: .diskHealth) == MetricDomain.diskHealth.minimumInterval)
    }

    @Test func lowPowerModeDoublesOnlyBackgroundIntervals() {
        var p = plan()
        p.lowPowerMode = true
        p.visible = [.cpu]
        #expect(p.interval(for: .cpu) == 1)            // an open menu still feels live
        #expect(p.interval(for: .memory) == 4)
        #expect(p.interval(for: .diskHealth) == 120)
    }

    @Test func disabledOrUnscheduledDomainsAreNeverDue() {
        var p = plan()
        #expect(p.interval(for: .weather) == nil)
        #expect(p.interval(for: .gpu) == nil)
        for second in 0..<4_000 {
            let due = p.takeDue(now: Double(second))
            #expect(!due.contains(.weather) && !due.contains(.gpu))
        }
        #expect(p.nextDue[.weather] == nil)
        p.visible = [.weather]
        #expect(p.interval(for: .weather) == nil)
    }

    @Test func disablingADomainForgetsItsSchedule() {
        var p = plan()
        _ = p.takeDue(now: 100)
        #expect(p.nextDue[.sensors] != nil)
        p.schedules[.sensors]?.enabled = false
        _ = p.takeDue(now: 101)
        #expect(p.nextDue[.sensors] == nil)
    }

    @Test func dueCountsMatchTheIntervalsOverTime() {
        var p = plan()
        var counts: [MetricDomain: Int] = [:]
        for tenth in 0..<(600 * 10) {
            for domain in p.takeDue(now: Double(tenth) / 10) { counts[domain, default: 0] += 1 }
        }
        #expect(counts[.cpu] == 300)
        #expect(counts[.sensors] == 200)
        #expect(counts[.diskHealth] == 10)
    }

    @Test func expediteMakesADomainDueNow() {
        var p = plan()
        _ = p.takeDue(now: 100)
        #expect(p.takeDue(now: 105).contains(.diskHealth) == false)
        p.expedite(.diskHealth, now: 105)
        #expect(p.takeDue(now: 105) == [.diskHealth])
        // Expediting something already due or unknown changes nothing.
        p.expedite(.gpu, now: 105)
        #expect(p.nextDue[.gpu] == nil)
        let before = p.nextDue[.cpu]
        p.expedite(.cpu, now: 200)
        #expect(p.nextDue[.cpu] == before)
    }

    @Test func timeUntilNext() {
        var p = plan()
        #expect(p.timeUntilNext(now: 50) == 0)             // nothing scheduled yet: due immediately
        _ = p.takeDue(now: 100)
        #expect(p.timeUntilNext(now: 100) == 2)
        #expect(p.timeUntilNext(now: 150) == 0)            // overdue clamps to zero
        #expect(SamplingPlan(schedules: [:]).timeUntilNext(now: 0) == nil)
    }

    @Test func defaultScheduleUsesTheDomainDefaults() {
        for domain in MetricDomain.allCases {
            let schedule = DomainSchedule.default(for: domain)
            #expect(schedule.enabled)
            #expect(schedule.backgroundInterval == domain.defaultInterval)
            #expect(schedule.visibleInterval == domain.visibleInterval)
            #expect(domain.visibleInterval <= domain.defaultInterval)
            #expect(domain.minimumInterval <= domain.visibleInterval)
        }
        #expect(DomainSchedule.default(for: .weather, enabled: false).enabled == false)
    }
}
