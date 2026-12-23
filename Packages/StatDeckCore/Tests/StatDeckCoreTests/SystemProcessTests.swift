import Foundation
import Testing
@testable import StatDeckCore

@Suite("System processes through /bin/ps")
struct SystemProcessTests {
    @Test func parsesRowsWithSpacesInPaths() {
        let output = """
            1     0  22384   0:05.12 /sbin/launchd
          415    88 248624 1234:56.78 /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer
         9001   501  10240   1:02:03 /Applications/Some App.app/Contents/MacOS/Some App
        garbage line
            7     0    abc   0:00.01 /bad/rss
        """
        let rows = SystemProcessTable.parse(output)
        #expect(rows.count == 3)
        #expect(rows[0] == SystemProcessEntry(pid: 1, uid: 0, residentBytes: 22384 * 1024, cpuSeconds: 5.12, path: "/sbin/launchd"))
        #expect(rows[1].uid == 88)
        #expect(abs(rows[1].cpuSeconds - (1234 * 60 + 56.78)) < 0.001)
        #expect(rows[2].path == "/Applications/Some App.app/Contents/MacOS/Some App")
        #expect(rows[2].cpuSeconds == 3723)
    }

    @Test func cpuTimeFormats() {
        #expect(SystemProcessTable.cpuSeconds("0:00.03") == 0.03)
        #expect(SystemProcessTable.cpuSeconds("12:34") == 754)
        #expect(SystemProcessTable.cpuSeconds("2-01:00:00") == 176_400)
        #expect(SystemProcessTable.cpuSeconds("") == nil)
        #expect(SystemProcessTable.cpuSeconds("1:2:3:4") == nil)
        #expect(SystemProcessTable.cpuSeconds("x:10") == nil)
    }

    @Test func appNamesForSystemPaths() {
        #expect(ProcessCollector.identity(forPath: "/Applications/Some App.app/Contents/MacOS/Some App", pid: 3).name == "Some App")
        #expect(ProcessCollector.identity(forPath: "/Applications/X.app/Contents/MacOS/Helpers/helper", pid: 3).name == "helper")
        #expect(ProcessCollector.identity(forPath: "/usr/libexec/logd", pid: 3).name == "logd")
    }

    /// launchd (PID 1) belongs to root, so `proc_pid_rusage` can't read it; the fake table
    /// supplies it, and the second read turns its CPU-time delta into usage.
    @Test func includesUnreadableProcessesFromTheTable() async {
        let clock = TableClock()
        let collector = ProcessCollector(logicalCores: 8, systemReadInterval: 0) { await clock.next() }
        await collector.setIncludeSystemProcesses(true)
        _ = await collector.collect(at: SampleInstant(monotonic: 100, wall: Date()))
        guard case .processes(let snapshot)? = await collector.collect(at: SampleInstant(monotonic: 102, wall: Date())) else {
            Issue.record("no process sample"); return
        }
        guard let launchd = snapshot.byCPU.first(where: { $0.pid == 1 }) else {
            Issue.record("launchd missing from the CPU list"); return
        }
        let cores = launchd.cpuCores
        let isSystem = launchd.isSystem
        #expect(isSystem)
        #expect(abs(cores - 0.5) < 0.01)   // 1 s of CPU over 2 s
        let launchdMemory = snapshot.byMemory.first(where: { $0.pid == 1 })?.memoryBytes ?? 0
        #expect(launchdMemory == 1 << 40)
        #expect(snapshot.systemCount >= 1)
        // Only unreadable processes come from ps; our own come from proc_pid_rusage.
        let ownPID = getpid()
        let selfFromTable = snapshot.byCPU.contains { $0.isSystem && $0.pid == ownPID }
        #expect(!selfFromTable)
    }

    @Test func offByDefault() async {
        let collector = ProcessCollector(logicalCores: 8, systemReadInterval: 0) { Issue.record("ps should not run"); return nil }
        _ = await collector.collect(at: SampleInstant(monotonic: 100, wall: Date()))
        if case .processes(let snapshot)? = await collector.collect(at: SampleInstant(monotonic: 102, wall: Date())) {
            #expect(snapshot.systemCount == 0)
            let anySystem = snapshot.byCPU.contains { $0.isSystem }
            #expect(!anySystem)
        }
    }

    @Test func migrationToVersion2() throws {
        var settings: [String: Any] = [
            "general": ["appearance": "system"],
            "time": ["showUpcomingEvents": false],
            "instruments": [["kind": "time", "sections": [["id": "calendar", "isVisible": true], ["id": "sun", "isVisible": true],
                                                          ["id": "moon", "isVisible": true]]],
                            ["kind": "cpu", "sections": [["id": "summary", "isVisible": true]]]],
        ]
        SettingsMigration.migrateToVersion2(&settings)
        #expect((settings["general"] as? [String: Any])?["includeSystemProcesses"] as? Bool == false)
        #expect((settings["time"] as? [String: Any])?["showUpcomingEvents"] as? Bool == true)
        let sections = ((settings["instruments"] as? [[String: Any]])?[0]["sections"] as? [[String: Any]]) ?? []
        #expect(sections.map { $0["isVisible"] as? Bool } == [true, false, false])
        #expect(MenuSectionCatalog.defaultSections(for: .time).filter(\.isVisible).map(\.id) == ["calendar", "events", "worldClocks"])
    }
}

private actor TableClock {
    private var cpu = 10.0
    func next() -> [SystemProcessEntry]? {
        defer { cpu += 1 }
        return [SystemProcessEntry(pid: 1, uid: 0, residentBytes: 1 << 40, cpuSeconds: cpu, path: "/sbin/launchd"),
                SystemProcessEntry(pid: getpid(), uid: getuid(), residentBytes: 1, cpuSeconds: cpu, path: "/self")]
    }
}
