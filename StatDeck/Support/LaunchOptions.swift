import Foundation

/// Switches used by UI tests and QA runs (`-StatDeckDataDirectory /tmp/x`, …). They are read
/// only from this launch's command-line arguments, never from saved preferences, so a stray
/// `defaults write` can't make a normal launch reset data or change behaviour.
enum LaunchOptions {
    private static let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)

    static func string(_ key: String) -> String? {
        (arguments[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func bool(_ key: String) -> Bool {
        switch arguments[key] {
        case let value as Bool: value
        case let value as String: ["yes", "true", "1"].contains(value.lowercased())
        case let value as NSNumber: value.boolValue
        default: false
        }
    }

    static var dataDirectory: String? { string("StatDeckDataDirectory") }
    /// Deleting data is honoured only together with an isolated data directory, so it can
    /// never touch the real Application Support folder.
    static var resetOnLaunch: Bool { dataDirectory != nil && bool("StatDeckResetOnLaunch") }
    static var skipOnboarding: Bool { bool("StatDeckSkipOnboarding") }
    static var preset: String? { string("StatDeckPreset") }
    static var startHidden: Bool { bool("StatDeckStartHidden") }
    static var qaHooks: Bool { bool("StatDeckQAHooks") }
    static var qaAppearance: String? { qaHooks ? string("StatDeckQAAppearance") : nil }
    /// QA only: write the onboarding pages as PNG files to this folder, then quit.
    static var onboardingSnapshotDirectory: String? { qaHooks ? string("StatDeckOnboardingSnapshots") : nil }
    /// QA only: behave as if macOS started StatDeck at login.
    /// Debug builds only: render the main and Settings windows to PNG files, then quit.
    static var uiSnapshotDirectory: String? { qaHooks ? string("StatDeckUISnapshots") : nil }
    static var qaLoginLaunch: Bool { qaHooks && bool("StatDeckQALoginLaunch") }
    static var uiTestSettingsFile: String? { string("StatDeckUITestSettingsFile") }
}
