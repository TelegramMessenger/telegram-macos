// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "NoticeModals",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "NoticeModals", targets: ["NoticeModals"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "NoticeModalChrome", path: "../NoticeModalChrome"),
    ],
    targets: [
        .target(
            name: "NoticeModals",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "NoticeModalChrome", package: "NoticeModalChrome"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/NoticeModals",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ]
)
