// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("AvatarUI", "../AvatarUI"),
    ("QuickSwitcher", "../QuickSwitcher"),
    ("SettingsUI", "../SettingsUI"),
    ("StickerSettingsUI", "../StickerSettingsUI"),
    ("PremiumUI", "../PremiumUI"),
]

let package = Package(
    name: "WidgetUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "WidgetUI", targets: ["WidgetUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "WidgetUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/WidgetUI"),
    ]
)
