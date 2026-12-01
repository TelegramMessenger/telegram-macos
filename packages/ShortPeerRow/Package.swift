// swift-tools-version:5.5

import PackageDescription

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]

let package = Package(
    name: "ShortPeerRow",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ShortPeerRow", targets: ["ShortPeerRow"]),
        .library(name: "ShortPeerRowShare", targets: ["ShortPeerRowShare"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "AvatarUI", path: "../AvatarUI"),
        .package(name: "PremiumStatusUI", path: "../PremiumStatusUI"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        .target(
            name: "ShortPeerRow",
            dependencies: common + [.product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                                    .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                                    .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                                    .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                                    .product(name: "AvatarUI", package: "AvatarUI", condition: nil),
                                    .product(name: "PremiumStatusUI", package: "PremiumStatusUI", condition: nil)],
            path: "Sources/ShortPeerRow"),
        .target(
            name: "ShortPeerRowShare",
            dependencies: common + [.product(name: "TelegramThemeShare", package: "TelegramTheme", condition: nil),
                                    .product(name: "TelegramContextShare", package: "TelegramContext", condition: nil),
                                    .product(name: "TelegramUtilsShare", package: "TelegramUtils", condition: nil),
                                    .product(name: "GeneralRowsShare", package: "GeneralRows", condition: nil),
                                    .product(name: "AvatarUIShare", package: "AvatarUI", condition: nil)],
            path: "Sources/ShortPeerRowShare",
            swiftSettings: [.define("SHARE")]),
        .testTarget(
            name: "ShortPeerRowTests",
            dependencies: [
                "ShortPeerRow",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/ShortPeerRowTests"),
    ]
)
