import Foundation

/// Runs one of macOS's own command-line tools (`/bin/ps`, `/usr/bin/nettop`) with fixed
/// arguments and returns its output. The wait happens on a dedicated utility queue, not a
/// Swift concurrency thread: that pool has one thread per core, and blocking one for a
/// subprocess would stall unrelated async work. A tool that hasn't finished after `timeout`
/// is ended, so a stuck one can't hold up its list for good.
enum SystemTool {
    private static let queue = DispatchQueue(label: "app.statdeck.system-tool", qos: .utility)

    static func output(of executable: String, arguments: [String], timeout: TimeInterval = 10) async -> String? {
        await withCheckedContinuation { continuation in
            queue.async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.environment = ["LC_ALL": "C"]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                do { try process.run() } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let watchdog = DispatchWorkItem { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
                defer { watchdog.cancel() }
                // Read before waiting: the output can be larger than a pipe buffer.
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: String(data: data, encoding: .utf8))
            }
        }
    }
}
