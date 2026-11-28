// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("AlertsUI", "../AlertsUI"),
    ("SystemPermissions", "../SystemPermissions"),
    ("GeneralRows", "../GeneralRows"),
    ("InputDataUI", "../InputDataUI"),
]

let package = Package(
    name: "PasscodeUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PasscodeUI", targets: ["PasscodeUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PasscodeUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PasscodeUI"),
        .testTarget(
            name: "PasscodeUITests",
            dependencies: [
                "PasscodeUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/PasscodeUITests"),
    ]
)
