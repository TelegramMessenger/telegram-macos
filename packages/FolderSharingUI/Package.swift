// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "FolderSharingUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "FolderSharingUI", targets: ["FolderSharingUI"])],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "ShortPeerRow", path: "../ShortPeerRow"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
    ],
    targets: [
        .target(name: "FolderSharingUI", dependencies: [
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "ShortPeerRow", package: "ShortPeerRow"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "HiddenChats", package: "HiddenChats"),
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "FolderSharingUITests", dependencies: ["FolderSharingUI"])
    ]
)
