// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "TelegramMediaUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramMediaUtils", targets: ["TelegramMediaUtils"]),
    ],
    dependencies: [
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramMediaPlayer", path: "../../submodules/telegram-ios/submodules/MediaPlayer"),
        .package(name: "FetchManager", path: "../FetchManager"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "TGGifConverter", path: "../TGGifConverter"),
        .package(name: "ArchiveUtils", path: "../ArchiveUtils"),
        .package(name: "DiceCache", path: "../DiceCache"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "FilePanels", path: "../FilePanels"),
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "AlertsUI", path: "../AlertsUI"),
        .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
    ],
    targets: [
        .target(
            name: "TelegramMediaUtils",
            dependencies: [
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramMediaPlayer", package: "TelegramMediaPlayer", condition: nil),
                .product(name: "FetchManager", package: "FetchManager", condition: nil),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TGGifConverterXPC", package: "TGGifConverter", condition: nil),
                .product(name: "ArchiveUtils", package: "ArchiveUtils", condition: nil),
                .product(name: "DiceCache", package: "DiceCache", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "FilePanels", package: "FilePanels", condition: nil),
                .product(name: "LockdownMode", package: "LockdownMode", condition: nil),
                .product(name: "AlertsUI", package: "AlertsUI", condition: nil),
            ],
            path: "Sources/TelegramMediaUtils"),
        .testTarget(
            name: "TelegramMediaUtilsTests",
            dependencies: [
                "TelegramMediaUtils",
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"),
            ],
            path: "Tests/TelegramMediaUtilsTests"),
    ]
)
