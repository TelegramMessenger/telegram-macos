// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "TelegramHelpers",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramHelpers", targets: ["TelegramHelpers"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "Zip", path: "../../submodules/Zip"),
    ],
    targets: [
        .target(
            name: "TelegramHelpers",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "Zip", package: "Zip", condition: nil),
            ],
            path: "Sources/TelegramHelpers",
            swiftSettings: [
                .unsafeFlags(["-Xfrontend", "-disable-autolink-framework", "-Xfrontend", "CryptoKit"]),
            ],
            linkerSettings: [
                .unsafeFlags(["-weak_framework", "CryptoKit"]),
            ]),
        .testTarget(
            name: "TelegramHelpersTests",
            dependencies: [
                "TelegramHelpers",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
            ],
            path: "Tests/TelegramHelpersTests"),
    ]
)
