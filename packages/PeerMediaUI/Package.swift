// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("MessageUtils", "../MessageUtils"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatUI", "../ChatUI"),
    ("AudioPlayerCore", "../AudioPlayerCore"),
    ("GalleryUI", "../GalleryUI"),
    ("InlineMediaGrid", "../InlineMediaGrid"),
    ("InputDataUI", "../InputDataUI"),
    ("FilePanels", "../FilePanels"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "PeerMediaUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PeerMediaUI", targets: ["PeerMediaUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PeerMediaUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PeerMediaUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PeerMediaUITests",
            dependencies: [
                "PeerMediaUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ChatHistoryModel", package: "ChatHistoryModel", condition: nil),
                .product(name: "MessageUtils", package: "MessageUtils", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/PeerMediaUITests"),
    ]
)
