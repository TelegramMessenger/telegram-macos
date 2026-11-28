// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AlertsUI", "../AlertsUI"),
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
]

let package = Package(
    name: "SelectPeersUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SelectPeersUI", targets: ["SelectPeersUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "SelectPeersUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/SelectPeersUI"),
    ]
)
