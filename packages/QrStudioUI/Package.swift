// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramContext", "../TelegramContext"),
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
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "QrStudioUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/QrStudioUI",
            resources: [.copy("Resources/QrStudioNoGifts.tgs")]),
        .testTarget(name: "QrStudioUITests", dependencies: [
            "QrStudioUI",
            .product(name: "rnoise", package: "rnoise"),
            .product(name: "SharedCore", package: "SharedCore"),
        ]),
    ]
)
