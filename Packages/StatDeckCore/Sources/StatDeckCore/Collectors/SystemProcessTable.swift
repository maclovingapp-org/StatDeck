import Foundation

/// One row of the system process table.
public struct SystemProcessEntry: Sendable, Hashable {
    public var pid: Int32
    public var uid: UInt32
    /// Resident memory. macOS does not expose other users' memory footprint to apps.
    public var residentBytes: UInt64
    /// Total CPU time used since the process started.
    public var cpuSeconds: Double
    public var path: String

    public init(pid: Int32, uid: UInt32, residentBytes: UInt64, cpuSeconds: Double, path: String) {
        self.pid = pid; self.uid = uid; self.residentBytes = residentBytes; self.cpuSeconds = cpuSeconds; self.path = path
    }
}

/// Reads the whole process table through `/bin/ps`.
///
/// macOS lets an app read resource usage only for its own user's processes. `/bin/ps` is part
/// of the signed, read-only system volume and is installed setuid root, so it can summarise
/// every process. StatDeck runs it with fixed arguments and a fixed environment, reads its
/// output, and gains no privileges itself: no password, helper tool or entitlement is involved.
public enum SystemProcessTable {
    public static let executable = "/bin/ps"
    /// `-ww` keeps long paths intact; `comm` is last so paths may contain spaces.
    public static let arguments = ["-axww", "-o", "pid=,uid=,rss=,time=,comm="]

    /// Runs `/bin/ps` off the caller's executor. Returns nil if it fails.
    public static func read() async -> [SystemProcessEntry]? {
        await SystemTool.output(of: executable, arguments: arguments).map(parse)
    }

    /// Parses `pid uid rss time comm` rows. Malformed rows are skipped.
    public static func parse(_ output: String) -> [SystemProcessEntry] {
        var entries: [SystemProcessEntry] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            var rest = line[...]
            func field() -> Substring? {
                rest = rest.drop { $0 == " " || $0 == "\t" }
                guard !rest.isEmpty else { return nil }
                let end = rest.firstIndex { $0 == " " || $0 == "\t" } ?? rest.endIndex
                defer { rest = rest[end...] }
                return rest[..<end]
            }
            guard let pidText = field(), let pid = Int32(pidText),
                  let uidText = field(), let uid = UInt32(uidText),
                  let rssText = field(), let rssKiB = UInt64(rssText),
                  let timeText = field(), let cpu = cpuSeconds(timeText) else { continue }
            let path = rest.drop { $0 == " " || $0 == "\t" }
            guard !path.isEmpty else { continue }
            entries.append(SystemProcessEntry(pid: pid, uid: uid, residentBytes: rssKiB &* 1024, cpuSeconds: cpu, path: String(path)))
        }
        return entries
    }

    /// Parses ps CPU time: `M:SS.ss`, `H:MM:SS` or `D-H:MM:SS`, with optional fractions.
    static func cpuSeconds(_ text: Substring) -> Double? {
        var days = 0.0
        var clock = text
        if let dash = text.firstIndex(of: "-") {
            guard let d = Double(text[..<dash]) else { return nil }
            days = d
            clock = text[text.index(after: dash)...]
        }
        let parts = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for part in parts {
            guard let value = Double(part), value >= 0 else { return nil }
            seconds = seconds * 60 + value
        }
        return days * 86_400 + seconds
    }
}
