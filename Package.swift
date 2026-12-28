// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WinMac",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "WinMac",
            targets: ["WinMac"]
        )
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "WinMac",
            dependencies: [],
            path: "Sources",
            resources: [.process("Localization")]
        ),
        .testTarget(
            name: "WinMacTests",
            dependencies: ["WinMac"]
        )
    ]
)
