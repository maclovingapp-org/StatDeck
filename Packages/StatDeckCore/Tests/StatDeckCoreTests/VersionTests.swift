import Foundation
import Testing
@testable import StatDeckCore

@Suite("Versioning")
struct VersionTests {
    @Test func parsesWellFormedVersions() throws {
        let v = try #require(SemanticVersion("1.2.3"))
        #expect(v == SemanticVersion(major: 1, minor: 2, patch: 3))
        #expect(v.description == "1.2.3")
        #expect(SemanticVersion("0.0.0") == SemanticVersion(major: 0, minor: 0, patch: 0))
        #expect(SemanticVersion("10.20.300")?.description == "10.20.300")
    }

    @Test(arguments: ["", "1", "1.2", "1.2.3.4", "a.b.c", "1..3", ".1.2", "1.2.", "-1.2.3", "+1.2.3", "1.2.3-beta",
                      "1.2.3+build", " 1.2.3", "1.2.3 ", "v1.2.3", "1.2.x", "١.٢.٣", "1,2,3"])
    func rejectsMalformedVersions(text: String) {
        #expect(SemanticVersion(text) == nil)
    }

    @Test func ordering() throws {
        func v(_ s: String) throws -> SemanticVersion { try #require(SemanticVersion(s)) }
        #expect(try v("1.2.3") < v("1.10.0"))
        #expect(try v("1.9.9") < v("2.0.0"))
        #expect(try v("2.0.0") > v("1.99.99"))
        #expect(try v("1.2.3") < v("1.2.4"))
        #expect(try !(v("1.2.3") < v("1.2.3")))
        #expect(try [v("2.0.0"), v("1.0.1"), v("1.0.0")].sorted() == [v("1.0.0"), v("1.0.1"), v("2.0.0")])
    }

    @Test func bumps() {
        let v = SemanticVersion(major: 1, minor: 4, patch: 7)
        #expect(v.bumped(.patch) == SemanticVersion(major: 1, minor: 4, patch: 8))
        #expect(v.bumped(.minor) == SemanticVersion(major: 1, minor: 5, patch: 0))
        #expect(v.bumped(.major) == SemanticVersion(major: 2, minor: 0, patch: 0))
        for bump in [SemanticVersion.Bump.major, .minor, .patch] { #expect(v.bumped(bump) > v) }
        #expect(SemanticVersion.Bump(rawValue: "minor") == .minor)
    }

    @Test func validateAcceptsConsistentVersions() {
        #expect(VersionInfo.validate(marketing: "1.2.3", build: "42").isEmpty)
        #expect(VersionInfo.validate(marketing: "1.2.3", build: "1", helperMarketing: "1.2.3").isEmpty)
    }

    @Test(arguments: ["1.2", "1.2.3.4", "one.two.three", ""])
    func validateRejectsMalformedMarketingVersions(marketing: String) {
        let problems = VersionInfo.validate(marketing: marketing, build: "5")
        #expect(problems.count == 1)
        #expect(problems.first?.contains("MAJOR.MINOR.PATCH") == true)
    }

    @Test(arguments: ["0", "-3", "abc", "", "1.5"])
    func validateRejectsNonPositiveBuilds(build: String) {
        let problems = VersionInfo.validate(marketing: "1.0.0", build: build)
        #expect(problems.count == 1)
        #expect(problems.first?.contains("positive integer") == true)
    }

    @Test func validateRejectsHelperMismatchAndAccumulates() {
        #expect(VersionInfo.validate(marketing: "1.2.3", build: "7", helperMarketing: "1.2.4").count == 1)
        #expect(VersionInfo.validate(marketing: "1.2", build: "0", helperMarketing: "1.2.4").count == 3)
    }

    @Test func display() {
        let info = VersionInfo(marketing: "1.2.3", build: "45", bundleIdentifier: "app.statdeck.StatDeck")
        #expect(info.display == "1.2.3 (45)")
    }

    /// Config/Version.xcconfig is the single source of truth for the app's version; it must
    /// always hold values the release script and About window accept.
    @Test func repositoryVersionConfigurationIsValid() throws {
        let config = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // StatDeckCoreTests
            .deletingLastPathComponent()      // Tests
            .deletingLastPathComponent()      // StatDeckCore
            .deletingLastPathComponent()      // Packages
            .deletingLastPathComponent()      // repository root
            .appendingPathComponent("Config/Version.xcconfig")
        guard let text = try? String(contentsOf: config, encoding: .utf8) else {
            print("Version.xcconfig not found at \(config.path); skipping repository version check")
            return
        }
        var values: [String: String] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("//") {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { values[parts[0]] = parts[1] }
        }
        let marketing = try #require(values["MARKETING_VERSION"])
        let build = try #require(values["CURRENT_PROJECT_VERSION"])
        #expect(VersionInfo.validate(marketing: marketing, build: build).isEmpty, "\(marketing) (\(build))")
    }
}
