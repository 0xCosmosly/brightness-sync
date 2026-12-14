// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MonitorControlSync",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MonitorControlSyncCore",
            targets: ["MonitorControlSyncCore"]
        ),
        .executable(
            name: "MonitorControlSync",
            targets: ["MonitorControlSyncApp"]
        )
    ],
    targets: [
        .target(
            name: "MonitorControlSyncCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "MonitorControlSyncApp",
            dependencies: ["MonitorControlSyncCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "MonitorControlSyncCoreTests",
            dependencies: ["MonitorControlSyncCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
