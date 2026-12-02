// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("FilePanels", "../FilePanels"),
    ("SelectPeersUI", "../SelectPeersUI"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "ComposeUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ComposeUI", targets: ["ComposeUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "ComposeUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ComposeUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ComposeUITests",
            dependencies: [
                "ComposeUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "rnoise", package: "rnoise", condition: nil),
            ],
            path: "Tests/ComposeUITests"),
    ]
)
