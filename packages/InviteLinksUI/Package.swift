// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("AvatarUI", "../AvatarUI"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("LocalAnimations", "../LocalAnimations"),
    ("AlertsUI", "../AlertsUI"),
    ("InputTextView", "../InputTextView"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("AppAnalytics", "../AppAnalytics"),
    ("TelegramMedia", "../TelegramMedia"),
    ("QRCodeUtils", "../QRCodeUtils"),
    ("FilePanels", "../FilePanels"),

]

let package = Package(
    name: "InviteLinksUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InviteLinksUI", targets: ["InviteLinksUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "InviteLinksUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/InviteLinksUI"),
    ]
)
