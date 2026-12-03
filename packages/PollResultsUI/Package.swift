// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("InputTextView", "../InputTextView"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("PremiumStatusUI", "../PremiumStatusUI"),
    ("StatisticsUI", "../StatisticsUI"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("FilePanels", "../FilePanels"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
]

let package = Package(
    name: "PollResultsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PollResultsUI", targets: ["PollResultsUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PollResultsUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PollResultsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PollResultsUITests",
            dependencies: [
                "PollResultsUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "rnoise", package: "rnoise"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
            ],
            path: "Tests/PollResultsUITests"),
    ]
)
