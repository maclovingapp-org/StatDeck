import Foundation

/// Every protected resource StatDeck can use. Nothing here is requested at launch; each is
/// requested only when the user turns on the feature that needs it.
public enum PermissionKind: String, Sendable, Hashable, CaseIterable, Identifiable {
    case notifications, location, calendars, bluetooth, systemProcesses, loginItem, privilegedHelper

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .notifications: String(localized: "Notifications")
        case .location: String(localized: "Location Services")
        case .calendars: String(localized: "Calendars")
        case .bluetooth: String(localized: "Bluetooth")
        case .systemProcesses: String(localized: "System processes")
        case .loginItem: String(localized: "Login Item")
        case .privilegedHelper: String(localized: "Privileged hardware helper")
        }
    }

    public var symbolName: String {
        switch self {
        case .notifications: "bell.badge"
        case .location: "location"
        case .calendars: "calendar"
        case .bluetooth: "dot.radiowaves.left.and.right"
        case .systemProcesses: "gearshape.2"
        case .loginItem: "power"
        case .privilegedHelper: "lock.shield"
        }
    }

    public var feature: String {
        switch self {
        case .notifications: String(localized: "Alerts from rules you create.")
        case .location: String(localized: "Weather for your current location, and the Wi-Fi network name (macOS ties both to Location access).")
        case .calendars: String(localized: "Events in the Time & Calendar menu and on the calendar.")
        case .bluetooth: String(localized: "AirPods and Beats battery levels.")
        case .systemProcesses: String(localized: "CPU and memory of system processes and other users' processes in the Top processes lists.")
        case .loginItem: String(localized: "Starting StatDeck when you log in.")
        case .privilegedHelper: String(localized: "Manual fan control.")
        }
    }

    public var reason: String {
        switch self {
        case .notifications: String(localized: "macOS requires permission before an app can show banners or alerts.")
        case .location: String(localized: "Weather needs your approximate coordinates, and macOS hides Wi-Fi network names from apps without Location access.")
        case .calendars: String(localized: "macOS only offers full access for reading events; StatDeck never creates, changes or deletes events.")
        case .bluetooth: String(localized: "Headphone battery levels are published through Bluetooth, which macOS protects.")
        case .systemProcesses: String(localized: "macOS lets apps measure only their own user's processes; reading the rest normally takes administrator rights. StatDeck gets them from macOS's built-in ps tool, which already has that access, so no administrator password, helper tool or extra privilege is needed.")
        case .loginItem: String(localized: "Login items are registered with macOS and listed in System Settings.")
        case .privilegedHelper: String(localized: "Changing fan speed requires writing to the System Management Controller, which only a root process can do.")
        }
    }

    public var dataAccessed: String {
        switch self {
        case .notifications: String(localized: "None. StatDeck only sends notifications.")
        case .location: String(localized: "Your coordinates, used on this Mac and sent (rounded) only to the weather provider you enabled.")
        case .calendars: String(localized: "Event titles, times and calendar names within the window you choose.")
        case .bluetooth: String(localized: "Names and battery levels of paired accessories.")
        case .systemProcesses: String(localized: "Names, CPU time and resident memory of every process. macOS doesn't expose system processes' disk, energy or memory-footprint figures this way.")
        case .loginItem: String(localized: "None.")
        case .privilegedHelper: String(localized: "Fan speeds and temperatures.")
        }
    }

    public var leavesMac: String {
        switch self {
        case .location: String(localized: "Only the coordinates of the place you want weather for, sent to the weather provider.")
        default: String(localized: "Nothing.")
        }
    }

    public var worksWithout: String {
        switch self {
        case .notifications: String(localized: "Rules still evaluate and are recorded in rule history; you just won't see banners.")
        case .location: String(localized: "Weather for manually added places, world clocks and astronomy all work without it.")
        case .calendars: String(localized: "The calendar grid, world clocks and astronomy work without it.")
        case .bluetooth: String(localized: "Magic Keyboard, Mouse and Trackpad levels are read without Bluetooth permission.")
        case .systemProcesses: String(localized: "Process lists show your own apps and processes; system processes are counted but not listed.")
        case .loginItem: String(localized: "Everything; open StatDeck yourself after logging in.")
        case .privilegedHelper: String(localized: "All monitoring, including fan speeds, works without it.")
        }
    }

    /// System Settings deep link (macOS 26 panes).
    public var settingsURL: URL? {
        switch self {
        case .notifications: URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        case .location: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocationServices")
        case .calendars: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Calendars")
        case .bluetooth: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Bluetooth")
        case .loginItem: URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        case .systemProcesses, .privilegedHelper: nil
        }
    }

    /// Numbered recovery steps using macOS 26 terminology.
    public var recoverySteps: [String] {
        switch self {
        case .notifications:
            [String(localized: "Open System Settings › Notifications."),
             String(localized: "Select StatDeck in the list of applications."),
             String(localized: "Turn on “Allow notifications” and choose Banners or Alerts.")]
        case .location:
            [String(localized: "Open System Settings › Privacy & Security › Location Services."),
             String(localized: "Make sure Location Services is on."),
             String(localized: "Turn on the switch next to StatDeck.")]
        case .calendars:
            [String(localized: "Open System Settings › Privacy & Security › Calendars."),
             String(localized: "Find StatDeck and choose “Full Access”.")]
        case .bluetooth:
            [String(localized: "Open System Settings › Privacy & Security › Bluetooth."),
             String(localized: "Turn on the switch next to StatDeck.")]
        case .systemProcesses:
            [String(localized: "Choose Include System Processes on this page. You can turn it off at any time.")]
        case .loginItem:
            [String(localized: "Open System Settings › General › Login Items & Extensions."),
             String(localized: "Under “Open at Login”, add or enable StatDeck.")]
        case .privilegedHelper:
            [String(localized: "Fan control needs a signed build of StatDeck. It cannot be enabled in this local build.")]
        }
    }
}

public enum PermissionState: String, Sendable, Hashable {
    case notRequested, granted, limited, denied, restricted, unavailable

    public var displayName: String {
        switch self {
        case .notRequested: String(localized: "Not requested")
        case .granted: String(localized: "Allowed")
        case .limited: String(localized: "Limited")
        case .denied: String(localized: "Denied")
        case .restricted: String(localized: "Restricted by policy")
        case .unavailable: String(localized: "Unavailable")
        }
    }
}

/// Maps framework authorization raw values to `PermissionState`. Raw integers keep the
/// mapping testable without instantiating framework managers.
public enum PermissionMapping {
    /// UNAuthorizationStatus: 0 notDetermined, 1 denied, 2 authorized, 3 provisional, 4 ephemeral.
    public static func notifications(rawStatus: Int) -> PermissionState {
        switch rawStatus {
        case 0: .notRequested
        case 1: .denied
        case 2: .granted
        case 3, 4: .limited
        default: .unavailable
        }
    }

    /// CLAuthorizationStatus: 0 notDetermined, 1 restricted, 2 denied, 3 authorizedAlways, 4 authorizedWhenInUse.
    public static func location(rawStatus: Int, servicesEnabled: Bool) -> PermissionState {
        guard servicesEnabled else { return rawStatus == 0 ? .notRequested : .restricted }
        switch rawStatus {
        case 0: return .notRequested
        case 1: return .restricted
        case 2: return .denied
        case 3, 4: return .granted
        default: return .unavailable
        }
    }

    /// EKAuthorizationStatus: 0 notDetermined, 1 restricted, 2 denied, 3 fullAccess, 4 writeOnly.
    public static func calendars(rawStatus: Int) -> PermissionState {
        switch rawStatus {
        case 0: .notRequested
        case 1: .restricted
        case 2: .denied
        case 3: .granted
        case 4: .limited      // write-only cannot read events
        default: .unavailable
        }
    }

    /// CBManagerAuthorization: 0 notDetermined, 1 restricted, 2 denied, 3 allowedAlways.
    public static func bluetooth(rawStatus: Int) -> PermissionState {
        switch rawStatus {
        case 0: .notRequested
        case 1: .restricted
        case 2: .denied
        case 3: .granted
        default: .unavailable
        }
    }

    /// SMAppService.Status: 0 notRegistered, 1 enabled, 2 requiresApproval, 3 notFound.
    public static func loginItem(rawStatus: Int) -> PermissionState {
        switch rawStatus {
        case 0: .notRequested
        case 1: .granted
        case 2: .denied
        case 3: .unavailable
        default: .unavailable
        }
    }
}
