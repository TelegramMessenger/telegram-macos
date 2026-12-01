// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("GeneralRows", "../GeneralRows"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
]

let package = Package(
    name: "EditTagLabelUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "EditTagLabelUI", targets: ["EditTagLabelUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "EditTagLabelUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/EditTagLabelUI"),
    ]
)
