// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("GeneralRows", "../GeneralRows"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("AlertsUI", "../AlertsUI"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("StatisticsUI", "../StatisticsUI"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("FilePanels", "../FilePanels"),
    ("LocalAnimations", "../LocalAnimations"),
    ("LocationUI", "../LocationUI"),
    ("GraphCore", "../../submodules/telegram-ios/submodules/GraphCore"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "PollResultsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PollResultsUI", targets: ["PollResultsUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PollResultsUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PollResultsUI"),
        .testTarget(
            name: "PollResultsUITests",
            dependencies: [
                "PollResultsUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise"),
                .product(name: "InputView", package: "InputView"),
                .product(name: "InputDataUI", package: "InputDataUI"),
            ],
            path: "Tests/PollResultsUITests"),
    ]
)
