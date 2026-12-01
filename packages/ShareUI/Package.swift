// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("MessageUtils", "../MessageUtils"),
    ("LocalAnimations", "../LocalAnimations"),
    ("GeneralRows", "../GeneralRows"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("AlertsUI", "../AlertsUI"),
    ("InputTextView", "../InputTextView"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatUI", "../ChatUI"),
    ("EntertainmentUI", "../EntertainmentUI"),
    ("ChatListUI", "../ChatListUI"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "ShareUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ShareUI", targets: ["ShareUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "ShareUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ShareUI"),
        .testTarget(
            name: "ShareUITests",
            dependencies: ["ShareUI", .product(name: "SharedCore", package: "SharedCore"), .product(name: "rnoise", package: "rnoise")],
            path: "Tests/ShareUITests"),
    ]
)
