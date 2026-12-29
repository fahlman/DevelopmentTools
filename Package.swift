// swift-tools-version: 6.4
import PackageDescription

/// The features that Swift 7 turns on by default, and strict memory safety. Warnings aren't errors here, because each
/// app builds these tools with its own Xcode, and a newer one may warn about something new. README.md gives the command
/// that checks for warnings.
let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("ImmutableWeakCaptures"),
    .strictMemorySafety(),
]

let package = Package(
    name: "DevelopmentTools",
    platforms: [.macOS("27.3")],
    products: [
        .executable(name: "check-launch", targets: ["check-launch"]),
        .executable(name: "check-launch-control", targets: ["check-launch-control"]),
    ],
    targets: [
        // What any of the tools may need.
        .target(name: "ToolSupport", swiftSettings: swiftSettings),
        // The launch check's rules, apart from the Mac they are checked on, so that tests can use a pretend one.
        .target(name: "LaunchChecking", dependencies: ["ToolSupport"], swiftSettings: swiftSettings),
        .executableTarget(name: "check-launch", dependencies: ["LaunchChecking", "ToolSupport"],
                          swiftSettings: swiftSettings),
        .executableTarget(name: "check-launch-control", dependencies: ["ToolSupport"], swiftSettings: swiftSettings),
        // The program inside the small apps that the control has the launch check accept or reject.
        .executableTarget(name: "LaunchFixture", swiftSettings: swiftSettings),
        .testTarget(name: "ToolSupportTests", dependencies: ["ToolSupport"], swiftSettings: swiftSettings),
        .testTarget(name: "LaunchCheckingTests", dependencies: ["LaunchChecking", "ToolSupport"],
                    swiftSettings: swiftSettings),
    ],
    swiftLanguageModes: [.v6]
)
