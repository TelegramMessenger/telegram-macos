// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("HotKey", "../HotKey"),
    ("SharedCore", "../SharedCore"),
    ("TelegramContext", "../TelegramContext"),
]

let package = Package(
    name: "PushToTalk",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PushToTalk", targets: ["PushToTalk"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PushToTalk",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PushToTalk"),
        .testTarget(
            name: "PushToTalkTests",
            dependencies: [
                "PushToTalk",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/PushToTalkTests"),
    ]
)
