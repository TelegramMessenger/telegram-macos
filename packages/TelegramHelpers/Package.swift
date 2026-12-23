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
        .package(name: "TelegramContext", path: "../TelegramContext"), .package(name: "TelegramTheme", path: "../TelegramTheme"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "Zip", path: "../../submodules/Zip"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
    ],
    targets: [
        .target(
            name: "TelegramHelpers",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil), .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "Zip", package: "Zip", condition: nil), .product(name: "LoomAppKit", package: "LoomAppKit"),
                .product(name: "ContentDigest", package: "BoundedInflate"),
            ],
            path: "Sources/TelegramHelpers"),
        .testTarget(
            name: "TelegramHelpersTests",
            dependencies: [
                "TelegramHelpers",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"), .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "ContentDigest", package: "BoundedInflate"),
            ],
            path: "Tests/TelegramHelpersTests"),
    ]
)
