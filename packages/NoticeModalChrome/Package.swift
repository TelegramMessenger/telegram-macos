// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "NoticeModalChrome",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "NoticeModalChrome", targets: ["NoticeModalChrome"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
    ],
    targets: [
        .target(
            name: "NoticeModalChrome",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/NoticeModalChrome"),
    ]
)
