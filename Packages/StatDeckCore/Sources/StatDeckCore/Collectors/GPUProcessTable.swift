import Foundation
import IOKit

/// Total GPU time one process has used, summed over its GPU clients.
public struct ProcessGPUTime: Sendable, Hashable {
    public var pid: Int32
    /// The name the GPU driver recorded, cut to about 16 characters.
    public var shortName: String
    public var nanoseconds: UInt64

    public init(pid: Int32, shortName: String, nanoseconds: UInt64) {
        self.pid = pid; self.shortName = shortName; self.nanoseconds = nanoseconds
    }
}

/// Per-process GPU time from the I/O Registry, the same source Activity Monitor's GPU
/// columns use. Each app that talks to the GPU owns user-client objects under the
/// accelerator; the driver records the creating process ("pid 610, WindowServer") and
/// `AppUsage` entries with `accumulatedGPUTime` in nanoseconds. Readable by any user.
public enum GPUProcessTable {
    public static func read() -> [ProcessGPUTime] {
        var totals: [Int32: ProcessGPUTime] = [:]
        IORegistry.forEachService(className: "IOAccelerator") { accelerator in
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &children) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(children) }
            while case let client = IOIteratorNext(children), client != 0 {
                defer { IOObjectRelease(client) }
                guard let creator = IORegistry.property("IOUserClientCreator", of: client) as? String,
                      let owner = parseCreator(creator) else { continue }
                let usage = IORegistry.property("AppUsage", of: client) as? [[String: Any]] ?? []
                let nanoseconds = gpuTime(usage)
                var entry = totals[owner.pid] ?? ProcessGPUTime(pid: owner.pid, shortName: owner.name, nanoseconds: 0)
                entry.nanoseconds &+= nanoseconds
                totals[owner.pid] = entry
            }
        }
        return Array(totals.values)
    }

    /// Parses "pid 610, WindowServer".
    static func parseCreator(_ text: String) -> (pid: Int32, name: String)? {
        guard text.hasPrefix("pid ") else { return nil }
        let rest = text.dropFirst(4)
        let comma = rest.firstIndex(of: ",") ?? rest.endIndex
        guard let pid = Int32(rest[..<comma].trimmingCharacters(in: .whitespaces)), pid > 0 else { return nil }
        let name = comma < rest.endIndex ? rest[rest.index(after: comma)...].trimmingCharacters(in: .whitespaces) : ""
        return (pid, name)
    }

    static func gpuTime(_ usage: [[String: Any]]) -> UInt64 {
        usage.reduce(0) { total, entry in
            let value = (entry["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0
            return total &+ value
        }
    }
}
