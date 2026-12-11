// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "HiddenChatHooks",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "HiddenChatHooks", targets: ["HiddenChatHooks"])],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(name: "HiddenChatHooks", dependencies: [
            .product(name: "SharedCore", package: "SharedCore"),
        ])
    ]
)
