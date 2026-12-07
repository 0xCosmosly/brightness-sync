// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BrightnessSync",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "BrightnessSyncCore",
            targets: ["BrightnessSyncCore"]
        ),
        .executable(
            name: "BrightnessSync",
            targets: ["BrightnessSyncApp"]
        )
    ],
    targets: [
        .target(
            name: "BrightnessSyncCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "BrightnessSyncApp",
            dependencies: ["BrightnessSyncCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "BrightnessSyncCoreTests",
            dependencies: ["BrightnessSyncCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
