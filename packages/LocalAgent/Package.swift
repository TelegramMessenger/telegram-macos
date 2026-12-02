// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("DocumentXPC", "../DocumentXPC"),
    ("TelegramContext", "../TelegramContext"),
    ("AgentAccessibility", "../AgentAccessibility"),
    ("LockdownMode", "../LockdownMode"),
    ("TelegramLinks", "../TelegramLinks"),
]

let package = Package(
    name: "LocalAgent",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LocalAgent", targets: ["LocalAgent"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
        .package(name: "Loom", path: "../Loom"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "LocalAgent",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "LoomAssetWire", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/LocalAgent",
            exclude: ["Resources/telegram-tools.json"],
            resources: [.copy("Resources/harness-marker.txt")]),
        .testTarget(
            name: "LocalAgentTests",
            dependencies: [
                "LocalAgent",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
            ],
            path: "Tests/LocalAgentTests"),
    ]
)
