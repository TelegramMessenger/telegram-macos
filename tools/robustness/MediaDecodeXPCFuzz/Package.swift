// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "MediaDecodeFuzz",
    platforms: [.macOS(.v12)],
    dependencies: [
        .package(name: "MediaDecodeXPC", path: "../../../packages/MediaDecodeXPC"),
        .package(name: "HLSPlayback", path: "../../../packages/HLSPlayback"),
        .package(name: "FuzzDriver", path: "../FuzzDriver"),
    ],
    targets: [
        .executableTarget(name: "MediaDecodeFuzz", dependencies: [
            .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
            .product(name: "MediaDecodeServer", package: "MediaDecodeXPC"),
            .product(name: "FuzzDriver", package: "FuzzDriver"),
        ]),
    ]
)
