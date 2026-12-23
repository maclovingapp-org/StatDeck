// swift-tools-version: 6.2
// StatDeckCore holds everything below the UI: metric acquisition, normalization,
// aggregation, persistence, rules, weather, astronomy and settings. The app target
// links it; the unit tests exercise it without a host application.
import PackageDescription

let package = Package(
    name: "StatDeckCore",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "StatDeckCore", targets: ["StatDeckCore"]),
    ],
    targets: [
        // Narrow C shims for IOKit interfaces that are awkward from Swift
        // (SMC struct calls, NVMe SMART COM plug-in, HID event sensors, IOReport).
        .target(
            name: "CStatDeckNative",
            path: "Sources/CStatDeckNative",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        .target(
            name: "StatDeckCore",
            dependencies: ["CStatDeckNative"],
            path: "Sources/StatDeckCore",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .enableUpcomingFeature("ExistentialAny"),
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("IOKit"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("DiskArbitration"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("Network"),
            ]
        ),
        .testTarget(
            name: "StatDeckCoreTests",
            dependencies: ["StatDeckCore"],
            path: "Tests/StatDeckCoreTests",
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
