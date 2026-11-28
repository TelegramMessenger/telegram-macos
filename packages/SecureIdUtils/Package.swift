// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "SecureIdUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SecureIdUtils", targets: ["SecureIdUtils"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TGPassportMRZ", path: "../TGPassportMRZ"),
    ],
    targets: [
        .target(
            name: "SecureIdUtils",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TGPassportMRZ", package: "TGPassportMRZ", condition: nil),
            ],
            path: "Sources/SecureIdUtils"),
    ]
)
