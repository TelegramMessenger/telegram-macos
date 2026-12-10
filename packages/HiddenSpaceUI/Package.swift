// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("BasicAlerts", "../BasicAlerts"),
    ("HiddenChats", "../HiddenChats"),
    ("HiddenSpace", "../HiddenSpace"),
]

let package = Package(
    name: "HiddenSpaceUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "HiddenSpaceUI", targets: ["HiddenSpaceUI"]),
    ],
    dependencies: [
        .package(name: "DustLayer", path: "../DustLayer"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "HiddenSpaceUI",
            dependencies: [
                .product(name: "RadialDust", package: "DustLayer"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/HiddenSpaceUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ]
)
