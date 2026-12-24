// swift-tools-version:5.9
import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package = Package(
    name: "OnDeviceSpeech",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SpeechRoutingCore", targets: ["SpeechRoutingCore"]),
    ] + (portableOnly ? [] : [
        .library(name: "OnDeviceSpeech", targets: ["OnDeviceSpeech"]),
    ]),
    dependencies: [
        .package(name: "Strings", path: "../Strings"),
    ] + (portableOnly ? [] : [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "ApiCredentials", path: "../ApiCredentials"),
        .package(name: "LiveCaptions", path: "../LiveCaptions"),
        .package(name: "DocumentXPC", path: "../DocumentXPC"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ]),
    targets: [
        .target(
            name: "SpeechRoutingCore",
            dependencies: [.product(name: "IdentifiedEquatable", package: "Strings")]),
        .testTarget(name: "SpeechRoutingCoreTests", dependencies: ["SpeechRoutingCore"]),
    ] + (portableOnly ? [] : [
        .target(name: "SpeechNative", linkerSettings: [.linkedLibrary("z")]),
        .target(
            name: "OnDeviceSpeech",
            dependencies: [
                "SpeechNative",
                "SpeechRoutingCore",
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
    ])
)
