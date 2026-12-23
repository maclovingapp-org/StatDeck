import Foundation

/// Bytes a process has sent and received on its network connections.
public struct ProcessNetworkCounters: Sendable, Hashable {
    public var pid: Int32
    /// nettop's name for the process, cut to about 15 characters.
    public var shortName: String
    public var bytesIn: UInt64
    public var bytesOut: UInt64

    public init(pid: Int32, shortName: String, bytesIn: UInt64, bytesOut: UInt64) {
        self.pid = pid; self.shortName = shortName; self.bytesIn = bytesIn; self.bytesOut = bytesOut
    }
}

/// Per-process network byte counts from macOS's built-in `/usr/bin/nettop`.
///
/// macOS has no public API for per-app network usage. `nettop` reads the kernel's network
/// statistics, which any user may read for every process, so no privileges are involved.
/// StatDeck runs it once per sample with fixed arguments and parses its CSV output.
public enum NetworkProcessTable {
    public static let executable = "/usr/bin/nettop"
    /// One sample (-L 1), per process (-P), raw byte counts (-x), no name lookups (-n).
    public static let arguments = ["-P", "-L", "1", "-x", "-n", "-J", "bytes_in,bytes_out"]

    public static func read() async -> [ProcessNetworkCounters]? {
        await SystemTool.output(of: executable, arguments: arguments).map(parse)
    }

    /// Parses rows like `Google Chrome H.75822,212475175,685321,`. The header and malformed
    /// rows are skipped; a name may itself contain dots, so the PID follows the last one.
    public static func parse(_ output: String) -> [ProcessNetworkCounters] {
        var rows: [ProcessNetworkCounters] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3, let dot = fields[0].lastIndex(of: "."),
                  let pid = Int32(fields[0][fields[0].index(after: dot)...]),
                  let bytesIn = UInt64(fields[1].trimmingCharacters(in: .whitespaces)),
                  let bytesOut = UInt64(fields[2].trimmingCharacters(in: .whitespaces)) else { continue }
            rows.append(ProcessNetworkCounters(pid: pid, shortName: String(fields[0][..<dot]), bytesIn: bytesIn, bytesOut: bytesOut))
        }
        return rows
    }
}
