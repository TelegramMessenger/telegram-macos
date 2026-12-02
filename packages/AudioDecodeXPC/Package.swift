// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AudioDecodeXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AudioDecodeCore", targets: ["AudioDecodeCore"]),
        .library(name: "AudioDecodeXPC", targets: ["AudioDecodeXPC"]),
        .library(name: "AudioDecodeServer", targets: ["AudioDecodeServer"]),
        .executable(name: "AudioDecodeServiceRunner", targets: ["AudioDecodeServiceRunner"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
    ],
    targets: [
        .target(name: "AudioDecodeCore", dependencies: [.product(name: "LoomAudioPayload", package: "Loom"), .product(name: "LoomPayloadTransport", package: "Loom")]),
        .target(name: "AudioDecodeXPC", dependencies: ["AudioDecodeCore", .product(name: "LoomAudioPayload", package: "Loom"), .product(name: "LoomPayloadTransport", package: "Loom")]),
        .target(name: "AudioDecodeServer", dependencies: ["AudioDecodeCore", .product(name: "LoomAudioPayload", package: "Loom"), .product(name: "LoomPayloadTransport", package: "Loom")], linkerSettings: [
            .linkedFramework("AudioToolbox"),
        ]),
        .executableTarget(name: "AudioDecodeServiceRunner", dependencies: ["AudioDecodeServer"]),
        .testTarget(name: "AudioDecodeXPCTests", dependencies: ["AudioDecodeCore", "AudioDecodeXPC", "AudioDecodeServer", .product(name: "LoomAudioPayload", package: "Loom"), .product(name: "LoomPayloadTransport", package: "Loom")], linkerSettings: [
            .linkedFramework("AVFoundation"),
        ]),
    ]
)
