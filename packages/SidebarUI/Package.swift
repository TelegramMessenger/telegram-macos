// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "SidebarUI",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "SidebarUI", targets: ["SidebarUI"])],
    dependencies: [
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "GeneralRows", path: "../GeneralRows"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
        .package(name: "LocalAnimations", path: "../LocalAnimations"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
    ],
    targets: [
        .target(name: "SidebarUI", dependencies: [
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "GeneralRows", package: "GeneralRows"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "HiddenChats", package: "HiddenChats"),
            .product(name: "LocalAnimations", package: "LocalAnimations"),
            .product(name: "AppAnalytics", package: "AppAnalytics", condition: nil)
        ]),
        .testTarget(name: "SidebarUITests", dependencies: ["SidebarUI"])
    ]
)
