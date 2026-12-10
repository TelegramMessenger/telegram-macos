// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "PeerAvatarHooks",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "PeerAvatarHooks", targets: ["PeerAvatarHooks"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "Loom", path: "../Loom"),
    ],
    targets: [
        .target(name: "PeerAvatarHooks", dependencies: [
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "LoomUI", package: "Loom"),
        ])
    ]
)
