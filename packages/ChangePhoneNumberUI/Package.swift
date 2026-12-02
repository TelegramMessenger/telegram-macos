// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "ChangePhoneNumberUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChangePhoneNumberUI", targets: ["ChangePhoneNumberUI"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "PhoneNumberUtils", path: "../PhoneNumberUtils"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "ChangePhoneNumberUI",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "PhoneNumberUtils", package: "PhoneNumberUtils", condition: nil),
                .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Sources/ChangePhoneNumberUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ]
)
