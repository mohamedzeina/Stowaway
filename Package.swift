// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Stowaway",
    // Provisional: SW-05 decides between macOS 13 and 14.
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "StowawayCore", targets: ["StowawayCore"]),
        .executable(name: "stowaway", targets: ["stowaway"]),
        .executable(name: "StowawayApp", targets: ["StowawayApp"]),
    ],
    targets: [
        // Everything Stowaway reads, explains and plans, independent of any UI.
        .target(name: "StowawayCore"),
        // Command-line tool for listing and inspecting background items.
        .executableTarget(
            name: "stowaway",
            dependencies: ["StowawayCore"]
        ),
        // The window app. scripts/bundle-app.sh (SW-04) will wrap it into Stowaway.app.
        .executableTarget(
            name: "StowawayApp",
            dependencies: ["StowawayCore"]
        ),
        .testTarget(
            name: "StowawayCoreTests",
            dependencies: ["StowawayCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
