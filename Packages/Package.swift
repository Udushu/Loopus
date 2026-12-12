// swift-tools-version: 6.0
// Pure Swift core of Loopus. Builds and tests on Linux, macOS and iOS.
// Dependency direction: AnalyticsCore -> Domain; NightscoutClient -> Domain. No third-party dependencies.

import PackageDescription

let package = Package(
    name: "LoopusPackages",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "Domain", targets: ["Domain"]),
        .library(name: "AnalyticsCore", targets: ["AnalyticsCore"]),
        .library(name: "NightscoutClient", targets: ["NightscoutClient"]),
    ],
    targets: [
        .target(name: "Domain", path: "Domain/Sources"),
        .testTarget(name: "DomainTests", dependencies: ["Domain"], path: "Domain/Tests"),

        .target(name: "AnalyticsCore", dependencies: ["Domain"], path: "AnalyticsCore/Sources"),
        .testTarget(name: "AnalyticsCoreTests", dependencies: ["AnalyticsCore", "Domain"], path: "AnalyticsCore/Tests"),

        .target(name: "NightscoutClient", dependencies: ["Domain"], path: "NightscoutClient/Sources"),
        .testTarget(name: "NightscoutClientTests", dependencies: ["NightscoutClient"], path: "NightscoutClient/Tests"),
    ],
    swiftLanguageModes: [.v6]
)
