// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
    ("ChatUI", "../ChatUI"),
    ("PeerInfoUI", "../PeerInfoUI"),
    ("LocalAnimations", "../LocalAnimations"),
]

let package = Package(
    name: "AboutFeatureUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AboutFeatureUI", targets: ["AboutFeatureUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "AboutFeatureUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/AboutFeatureUI"),
    ]
)
