import Foundation

extension MetricDomain: CodingKeyRepresentable {}

/// Semantic version with validation. `MARKETING_VERSION` in Config/Version.xcconfig is the
/// single source of truth; the build injects it into Info.plist and the About window.
public struct SemanticVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public var major: Int
    public var minor: Int
    public var patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major; self.minor = minor; self.patch = patch
    }

    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]),
              a >= 0, b >= 0, c >= 0, parts.allSatisfy({ $0.allSatisfy(\.isNumber) && !$0.isEmpty }) else { return nil }
        self.init(major: a, minor: b, patch: c)
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (a: SemanticVersion, b: SemanticVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }

    public enum Bump: String, Sendable { case major, minor, patch }

    public func bumped(_ bump: Bump) -> SemanticVersion {
        switch bump {
        case .major: SemanticVersion(major: major + 1, minor: 0, patch: 0)
        case .minor: SemanticVersion(major: major, minor: minor + 1, patch: 0)
        case .patch: SemanticVersion(major: major, minor: minor, patch: patch + 1)
        }
    }
}

public struct VersionInfo: Sendable, Hashable {
    public var marketing: String
    public var build: String
    public var bundleIdentifier: String

    public static func current(bundle: Bundle = .main) -> VersionInfo {
        VersionInfo(marketing: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0",
                    build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
                    bundleIdentifier: bundle.bundleIdentifier ?? "app.statdeck.StatDeck")
    }

    public var display: String { "\(marketing) (\(build))" }

    /// Checks that the displayed version, bundle version and any helper version agree and
    /// are well formed. Used by tests and by the release script's verification step.
    public static func validate(marketing: String, build: String, helperMarketing: String? = nil) -> [String] {
        var problems: [String] = []
        if SemanticVersion(marketing) == nil { problems.append("Marketing version \"\(marketing)\" is not MAJOR.MINOR.PATCH") }
        if Int(build) == nil || (Int(build) ?? 0) < 1 { problems.append("Build number \"\(build)\" is not a positive integer") }
        if let helperMarketing, helperMarketing != marketing {
            problems.append("Helper version \(helperMarketing) does not match app version \(marketing)")
        }
        return problems
    }
}
