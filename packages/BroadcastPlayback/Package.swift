// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "BroadcastPlayback",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "BroadcastPlayback", targets: ["BroadcastPlayback"])],
    dependencies: [.package(name: "HLSPlayback", path: "../HLSPlayback"), .package(name: "TelegramRust", path: "../TelegramRust")],
    targets: [
        .target(name: "BroadcastPlayback", dependencies: [
            .product(name: "HLSPlayback", package: "HLSPlayback"), .product(name: "TelegramRust", package: "TelegramRust"),
        ], path: "Sources"),
        .testTarget(name: "BroadcastPlaybackTests", dependencies: ["BroadcastPlayback"]),
    ]
)
