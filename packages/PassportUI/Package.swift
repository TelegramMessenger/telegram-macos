// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "PassportUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PassportUI", targets: ["PassportUI"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "AvatarUI", path: "../AvatarUI"),
        .package(name: "AlertsUI", path: "../AlertsUI"),
        .package(name: "TelegramMediaUtils", path: "../TelegramMediaUtils"),
        .package(name: "SecureIdUtils", path: "../SecureIdUtils"),
        .package(name: "TelegramLinks", path: "../TelegramLinks"),
        .package(name: "PhoneNumberUtils", path: "../PhoneNumberUtils"),
        .package(name: "TGPassportMRZ", path: "../TGPassportMRZ"),
        .package(name: "OCR", path: "../OCR"),
        .package(name: "FilePanels", path: "../FilePanels"),
        .package(name: "PhoneInputUI", path: "../PhoneInputUI"),
    ],
    targets: [
        .target(
            name: "PassportUI",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "GeneralRows", package: "GeneralRows", condition: nil),
                .product(name: "InputDataUI", package: "InputDataUI", condition: nil),
                .product(name: "AvatarUI", package: "AvatarUI", condition: nil),
                .product(name: "AlertsUI", package: "AlertsUI", condition: nil),
                .product(name: "TelegramMediaUtils", package: "TelegramMediaUtils", condition: nil),
                .product(name: "SecureIdUtils", package: "SecureIdUtils", condition: nil),
                .product(name: "TelegramLinks", package: "TelegramLinks", condition: nil),
                .product(name: "PhoneNumberUtils", package: "PhoneNumberUtils", condition: nil),
                .product(name: "TGPassportMRZ", package: "TGPassportMRZ", condition: nil),
                .product(name: "OCR", package: "OCR", condition: nil),
                .product(name: "FilePanels", package: "FilePanels", condition: nil),
                .product(name: "PhoneInputUI", package: "PhoneInputUI", condition: nil),
            ],
            path: "Sources/PassportUI"),
    ]
)
