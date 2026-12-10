// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OnDeviceSpeech",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "OnDeviceSpeech", targets: ["OnDeviceSpeech"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(path: "../ApiCredentials"),
    ],
    targets: [
        .target(name: "SpeechNative", linkerSettings: [.linkedLibrary("z")]),
        .target(
            name: "OnDeviceSpeech",
            dependencies: ["SpeechNative", .product(name: "SharedCore", package: "SharedCore"), .product(name: "ApiCredentials", package: "ApiCredentials")]
        ),
    ]
)
