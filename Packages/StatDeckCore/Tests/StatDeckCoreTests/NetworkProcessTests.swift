import Foundation
import Testing
@testable import StatDeckCore

@Suite("Per-app network usage through nettop")
struct NetworkProcessTests {
    @Test func parsesNettopRows() {
        let output = """
        ,bytes_in,bytes_out,
        launchd.1,0,0,
        Google Chrome H.75822,212475175,685321,
        com.apple.Web.Content.9001,10,20,
        broken line
        noPID,1,2,
        """
        let rows = NetworkProcessTable.parse(output)
        #expect(rows.count == 3)
        #expect(rows[1] == ProcessNetworkCounters(pid: 75822, shortName: "Google Chrome H", bytesIn: 212_475_175, bytesOut: 685_321))
        #expect(rows[2].shortName == "com.apple.Web.Content")
        #expect(rows[2].pid == 9001)
    }

    @Test func helpersCountTowardTheirApp() {
        let renderer = ProcessCollector.appIdentity(
            path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)",
            fallbackName: "Google Chrome H")
        let main = ProcessCollector.appIdentity(path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", fallbackName: "Google Chrome")
        #expect(renderer.key == main.key)
        #expect(renderer.name == "Google Chrome")
        #expect(renderer.path == "/Applications/Google Chrome.app")
        let daemon = ProcessCollector.appIdentity(path: "/usr/sbin/mDNSResponder", fallbackName: "mDNSResponder")
        #expect(daemon.name == "mDNSResponder")
        let unknown = ProcessCollector.appIdentity(path: nil, fallbackName: "gone")
        #expect(unknown.name == "gone")
        #expect(unknown.path == nil)
    }

    /// launchd (PID 1) gains 2000 bytes in and 500 out per read; this test process's counter
    /// shrinks, which counts as no traffic: it stays in the list at zero, below launchd.
    @Test func ratesFromDeltas() async {
        let feed = NettopFeed()
        let collector = ProcessCollector(logicalCores: 8, readSystemTable: { nil }, readNetworkTable: { await feed.next() })
        await collector.setIncludeNetwork(true)
        let first = await collector.collect(at: SampleInstant(monotonic: 10, wall: Date()))
        if case .processes(let snapshot)? = first {
            let baselineOnly = snapshot.byNetwork == nil
            #expect(baselineOnly, "the first read only sets a baseline")
        }
        guard case .processes(let snapshot)? = await collector.collect(at: SampleInstant(monotonic: 12, wall: Date())),
              let apps = snapshot.byNetwork, let top = apps.first else {
            Issue.record("no network usage"); return
        }
        let name = top.name, inRate = top.inPerSecond, outRate = top.outPerSecond, count = apps.count
        #expect(name == "launchd")
        #expect(abs(inRate - 1000) < 0.01)
        #expect(abs(outRate - 250) < 0.01)
        #expect(count == 2, "idle apps stay listed")
        let idle = apps.last?.totalPerSecond ?? -1
        #expect(idle == 0)

        // A read with no new launchd traffic ranks it by that: zero, with the idle apps.
        await feed.pause()
        guard case .processes(let later)? = await collector.collect(at: SampleInstant(monotonic: 14, wall: Date())),
              let laterApps = later.byNetwork else { Issue.record("no third sample"); return }
        let laterLaunchd = laterApps.first { $0.name == "launchd" }?.totalPerSecond ?? -1
        let laterCount = laterApps.count
        #expect(laterLaunchd == 0)
        #expect(laterCount == 2)
    }

    @Test func idleAppsOrderedByTotalTransferred() async {
        let collector = ProcessCollector(logicalCores: 8, readSystemTable: { nil }, readNetworkTable: {
            [ProcessNetworkCounters(pid: 1, shortName: "launchd", bytesIn: 10, bytesOut: 0),
             ProcessNetworkCounters(pid: getpid(), shortName: "tests", bytesIn: 5_000_000, bytesOut: 0)]
        })
        await collector.setIncludeNetwork(true)
        _ = await collector.collect(at: SampleInstant(monotonic: 10, wall: Date()))
        guard case .processes(let snapshot)? = await collector.collect(at: SampleInstant(monotonic: 12, wall: Date())),
              let apps = snapshot.byNetwork else { Issue.record("no network usage"); return }
        let names = apps.map(\.name)
        #expect(names.count == 2)
        #expect(names.last == "launchd", "the app that has moved more data ranks first among idle apps")
    }

    @Test func offUnlessAsked() async {
        let collector = ProcessCollector(logicalCores: 8, readSystemTable: { nil }, readNetworkTable: {
            Issue.record("nettop should not run"); return nil
        })
        _ = await collector.collect(at: SampleInstant(monotonic: 10, wall: Date()))
        if case .processes(let snapshot)? = await collector.collect(at: SampleInstant(monotonic: 12, wall: Date())) {
            let none = snapshot.byNetwork == nil
            #expect(none)
        }
    }

    @Test func newSectionsKeepTheirCatalogPosition() {
        var settings = DeckSettings.default
        let index = settings.instruments.firstIndex { $0.kind == .network }!
        settings.instruments[index].sections = ["rates", "history", "interfaces", "wifi", "latency", "publicIP"].map { MenuSection(id: $0) }
        settings.sanitize()
        #expect(settings.instruments[index].sections.map(\.id) == ["rates", "history", "apps", "interfaces", "wifi", "latency", "publicIP"])
    }
}

private actor NettopFeed {
    private var round: UInt64 = 0
    private var paused = false
    func pause() { paused = true; round -= 1 }   // repeat the last counts
    func next() -> [ProcessNetworkCounters]? {
        defer { if !paused { round += 1 } }
        return [
            ProcessNetworkCounters(pid: 1, shortName: "launchd", bytesIn: 10_000 + round * 2000, bytesOut: 500 + round * 500),
            ProcessNetworkCounters(pid: getpid(), shortName: "tests", bytesIn: 9000 - round * 1000, bytesOut: 0),
        ]
    }
}
