// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "PhoneNumberUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PhoneNumberUtils", targets: ["PhoneNumberUtils"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
    ],
    targets: [
        .target(
            name: "PhoneNumberUtils",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
            ],
            path: "Sources/PhoneNumberUtils"),
        .testTarget(
            name: "PhoneNumberUtilsTests",
            dependencies: [
                "PhoneNumberUtils",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
            ]),
    ]
)
