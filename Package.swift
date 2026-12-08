// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Stowaway",
    // macOS 14 (SW-05): needed for @Observable, and the same as Steadio.
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "StowawayCore", targets: ["StowawayCore"]),
        .executable(name: "stowaway", targets: ["stowaway"]),
        .executable(name: "StowawayApp", targets: ["StowawayApp"]),
    ],
    targets: [
        // Everything Stowaway reads, explains and plans, independent of any UI.
        // KnownItems.json (SW-25) is copied into Stowaway_StowawayCore.bundle;
        // scripts/bundle-app.sh puts that bundle in the app's Resources.
        .target(name: "StowawayCore", resources: [.copy("KnownItems.json")]),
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
