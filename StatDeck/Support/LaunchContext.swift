import AppKit
import Darwin

/// Whether macOS started StatDeck as part of logging in, either as its login item or by
/// reopening apps that were running at logout. Then StatDeck starts with only its menu-bar
/// instruments, like any menu-bar app; opening it any other way shows its window.
@MainActor
enum LaunchContext {
    /// Login launches more than this long after the user logged in are treated as manual.
    static let loginWindow: TimeInterval = 120

    /// Call from applicationDidFinishLaunching, while the launch event is still current.
    static func launchedAtLogin(now: Date = Date()) -> Bool {
        if LaunchOptions.qaLoginLaunch { return true }
        // Launch Services marks a login item's open-application event. It isn't documented for
        // SMAppService login items, so a launch just after login counts too.
        if let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == kAEOpenApplication,
           event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            return true
        }
        guard let login = consoleLoginDate() else { return false }
        return now.timeIntervalSince(login) < loginWindow
    }

    /// When the current user logged in at the Mac's screen, from the login records.
    static func consoleLoginDate() -> Date? {
        let user = NSUserName()
        var latest: Date?
        setutxent()
        defer { endutxent() }
        while let entry = getutxent() {
            guard entry.pointee.ut_type == USER_PROCESS else { continue }
            let line = withUnsafeBytes(of: entry.pointee.ut_line) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let name = withUnsafeBytes(of: entry.pointee.ut_user) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard line == "console", name == user else { continue }
            let date = Date(timeIntervalSince1970: TimeInterval(entry.pointee.ut_tv.tv_sec))
            if latest.map({ date > $0 }) ?? true { latest = date }
        }
        return latest
    }
}
