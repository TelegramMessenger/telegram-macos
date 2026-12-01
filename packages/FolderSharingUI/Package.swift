// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "FolderSharingUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "FolderSharingUI", targets: ["FolderSharingUI"])],
    dependencies: [
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
    ],
    targets: [
        .target(name: "FolderSharingUI", dependencies: [
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "GeneralRows", package: "GeneralRows"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "HiddenChats", package: "HiddenChats"),
            .product(name: "AppAnalytics", package: "AppAnalytics")
        ]),
        .testTarget(name: "FolderSharingUITests", dependencies: ["FolderSharingUI"])
    ]
)
