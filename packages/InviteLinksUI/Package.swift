// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("InputTextView", "../InputTextView"),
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
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "InviteLinksUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/InviteLinksUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ]
)
