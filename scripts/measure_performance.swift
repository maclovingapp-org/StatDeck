// Measures a running StatDeck process from the outside with proc_pid_rusage:
// average CPU (share of one core), wake-ups per second, and memory footprint over time.
//   swift scripts/measure_performance.swift <pid> <seconds> [interval]
import Foundation
import Darwin

let args = CommandLine.arguments
guard args.count >= 3, let pid = Int32(args[1]), let duration = Double(args[2]) else {
    print("usage: measure_performance.swift <pid> <seconds> [interval]"); exit(2)
}
let interval = args.count > 3 ? Double(args[3])! : 60
var timebase = mach_timebase_info_data_t(); mach_timebase_info(&timebase)

func sample() -> (cpu: Double, wakeups: UInt64, footprint: UInt64)? {
    var info = rusage_info_v6()
    let status = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) } }
    guard status == 0 else { return nil }
    let ns = Double(info.ri_user_time + info.ri_system_time) * Double(timebase.numer) / Double(timebase.denom)
    return (ns / 1e9, info.ri_pkg_idle_wkups + info.ri_interrupt_wkups, info.ri_phys_footprint)
}

guard let first = sample() else { print("cannot read pid \(pid)"); exit(1) }
let start = Date()
var previous = first
var footprints: [UInt64] = [first.footprint]
print("t(s)\tcpu%(interval)\twakeups/s\tfootprint(MB)")
while Date().timeIntervalSince(start) < duration {
    Thread.sleep(forTimeInterval: interval)
    guard let now = sample() else { print("process exited"); exit(1) }
    let cpu = (now.cpu - previous.cpu) / interval * 100
    let wake = Double(now.wakeups - previous.wakeups) / interval
    footprints.append(now.footprint)
    print(String(format: "%.0f\t%.2f\t%.1f\t%.1f", Date().timeIntervalSince(start), cpu, wake, Double(now.footprint) / 1_048_576))
    previous = now
}
let elapsed = Date().timeIntervalSince(start)
let last = previous
print(String(format: "SUMMARY duration=%.0fs avgCPU=%.2f%% avgWakeups=%.1f/s footprintStart=%.1fMB footprintEnd=%.1fMB footprintMax=%.1fMB",
             elapsed, (last.cpu - first.cpu) / elapsed * 100, Double(last.wakeups - first.wakeups) / elapsed,
             Double(first.footprint) / 1_048_576, Double(last.footprint) / 1_048_576, Double(footprints.max()!) / 1_048_576))
