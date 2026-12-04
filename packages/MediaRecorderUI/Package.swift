// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("InputDataUI", "../InputDataUI"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("OpusBinding", "../../submodules/telegram-ios/submodules/OpusBinding"),
]

let package = Package(
    name: "MediaRecorderUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaRecorderUI", targets: ["MediaRecorderUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "MediaRecorderUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/MediaRecorderUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "MediaRecorderUITests",
            dependencies: [
                "MediaRecorderUI",
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Tests/MediaRecorderUITests"),
    ]
)
