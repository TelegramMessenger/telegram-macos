// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OnDeviceSpeech",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "OnDeviceSpeech", targets: ["OnDeviceSpeech"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "ApiCredentials", path: "../ApiCredentials"),
        .package(name: "LiveCaptions", path: "../LiveCaptions"),
        .package(name: "DocumentXPC", path: "../DocumentXPC"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(name: "SpeechNative", linkerSettings: [.linkedLibrary("z")]),
        .target(
            name: "OnDeviceSpeech",
            dependencies: [
                "SpeechNative",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "LiveCaptions", package: "LiveCaptions"),
                .product(name: "DocumentXPC", package: "DocumentXPC", condition: .when(platforms: [.macOS])),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/OnDeviceSpeech"),
        .testTarget(
            name: "OnDeviceSpeechTests",
            dependencies: [
                "OnDeviceSpeech",
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "DocumentServer", package: "DocumentXPC"),
                .product(name: "SharedCore", package: "SharedCore"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Tests/OnDeviceSpeechTests"),
    ]
)
