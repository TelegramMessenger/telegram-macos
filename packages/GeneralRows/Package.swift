// swift-tools-version:5.5

import PackageDescription

let common: [Target.Dependency] = [
    .product(name: "SharedCore", package: "SharedCore"),
]

let package = Package(
    name: "GeneralRows",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "GeneralRows", targets: ["GeneralRows"]),
        .library(name: "GeneralRowsShare", targets: ["GeneralRowsShare"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
        .package(name: "TelegramMedia", path: "../TelegramMedia"),
    ],
    targets: [
        .target(
            name: "GeneralRows",
            dependencies: common + [.product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                                    .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                                    .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                                    .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                                    .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil)],
            path: "Sources/GeneralRows"),
        .target(
            name: "GeneralRowsShare",
            dependencies: common + [.product(name: "TelegramThemeShare", package: "TelegramTheme", condition: nil),
                                    .product(name: "TelegramUtilsShare", package: "TelegramUtils", condition: nil)],
            path: "Sources/GeneralRowsShare",
            swiftSettings: [.define("SHARE")]),
        .testTarget(
            name: "GeneralRowsTests",
            dependencies: [
                "GeneralRows",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "rnoise", package: "rnoise"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil)
            ]
        ),
    ]
)
