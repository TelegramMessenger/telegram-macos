// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("TelegramContext", "../TelegramContext"),
    ("DiceCache", "../DiceCache"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("LocalAnimations", "../LocalAnimations"),
    ("FilePanels", "../FilePanels"),
    ("UniqueGiftBackground", "../UniqueGiftBackground"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
]

let package = Package(
    name: "QrStudioUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "QrStudioUI", targets: ["QrStudioUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "QrStudioUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/QrStudioUI",
            exclude: ["Loom"], resources: [.copy("Resources/QrStudioNoGifts.tgs")], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "QrStudioUITests", dependencies: [
            "QrStudioUI",
            .product(name: "rnoise", package: "rnoise"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
        ]),
    ]
)
