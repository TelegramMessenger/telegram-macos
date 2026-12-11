// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "PassportUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PassportUI", targets: ["PassportUI"]),
    ],
    dependencies: [
        .package(name: "FilePanelHooks", path: "../FilePanelHooks"),
        .package(name: "PeerAvatarHooks", path: "../PeerAvatarHooks"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "BasicAlerts", path: "../BasicAlerts"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"),
        .package(name: "SecureIdUtils", path: "../SecureIdUtils"),
        .package(name: "TelegramLinks", path: "../TelegramLinks"),
        .package(name: "PhoneNumberUtils", path: "../PhoneNumberUtils"),
        .package(name: "TGPassportMRZ", path: "../TGPassportMRZ"),
        .package(name: "OCR", path: "../OCR"),
    ],
    targets: [
        .target(
            name: "PassportUI",
            dependencies: [
                .product(name: "FilePanelHooks", package: "FilePanelHooks"),
                .product(name: "PeerAvatarHooks", package: "PeerAvatarHooks"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "BasicAlerts", package: "BasicAlerts", condition: nil),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages", condition: nil),
                .product(name: "SecureIdUtils", package: "SecureIdUtils", condition: nil),
                .product(name: "TelegramLinks", package: "TelegramLinks", condition: nil),
                .product(name: "PhoneNumberUtils", package: "PhoneNumberUtils", condition: nil),
                .product(name: "TGPassportMRZ", package: "TGPassportMRZ", condition: nil),
                .product(name: "OCR", package: "OCR", condition: nil),
            ],
            path: "Sources/PassportUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PassportUITests",
            dependencies: [
                "PassportUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "SecureIdUtils", package: "SecureIdUtils"),
            ]),
    ]
)
