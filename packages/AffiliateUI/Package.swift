// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "AffiliateUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AffiliateUI", targets: ["AffiliateUI"]),
    ],
    dependencies: [
        .package(name: "HiddenChatHooks", path: "../HiddenChatHooks"),
        .package(name: "PeerAvatarHooks", path: "../PeerAvatarHooks"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "ModalAlerts", path: "../ModalAlerts"),
        .package(name: "LoomPeerImages", path: "../LoomPeerImages"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "AffiliateUI",
            dependencies: [
                .product(name: "HiddenChatHooks", package: "HiddenChatHooks"),
                .product(name: "PeerAvatarHooks", package: "PeerAvatarHooks"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "ModalAlerts", package: "ModalAlerts", condition: nil),
                .product(name: "LoomPeerImages", package: "LoomPeerImages"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/AffiliateUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "AffiliateUITests", dependencies: ["AffiliateUI", .product(name: "SharedCore", package: "SharedCore"), .product(name: "TelegramContext", package: "TelegramContext"), .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomCore", package: "Loom")]),
    ]
)
