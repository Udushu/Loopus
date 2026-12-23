// swift-tools-version: 6.1
// Local cache of Nightscout data (ADR 0005). Apple platforms only; tested in ios-ci on macOS.
// Depends on the pure core package and on GRDB, pinned exactly.

import PackageDescription

let package = Package(
    name: "Persistence",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "Persistence", targets: ["Persistence"]),
    ],
    dependencies: [
        .package(path: "../Packages"),
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1"),
    ],
    targets: [
        .target(
            name: "Persistence",
            dependencies: [
                .product(name: "Domain", package: "Packages"),
                .product(name: "NightscoutClient", package: "Packages"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "Sources"
        ),
        .testTarget(
            name: "PersistenceTests",
            dependencies: [
                "Persistence",
                .product(name: "AnalyticsCore", package: "Packages"),
                .product(name: "Domain", package: "Packages"),
                .product(name: "NightscoutClient", package: "Packages"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "Tests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
