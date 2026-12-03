// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "AffiliateUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AffiliateUI", targets: ["AffiliateUI"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "AvatarUI", path: "../AvatarUI"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "AlertsUI", path: "../AlertsUI"),
        .package(name: "SceneEffects", path: "../SceneEffects"),
        .package(name: "ShortPeerRow", path: "../ShortPeerRow"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "AffiliateUI",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "AvatarUI", package: "AvatarUI", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "AlertsUI", package: "AlertsUI", condition: nil),
                .product(name: "SceneEffects", package: "SceneEffects", condition: nil),
                .product(name: "ShortPeerRow", package: "ShortPeerRow"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/AffiliateUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "AffiliateUITests", dependencies: ["AffiliateUI", .product(name: "SharedCore", package: "SharedCore"), .product(name: "TelegramContext", package: "TelegramContext"), .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomCore", package: "Loom")]),
    ]
)
