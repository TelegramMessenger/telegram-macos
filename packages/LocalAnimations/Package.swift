// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "LocalAnimations",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LocalAnimations", targets: ["LocalAnimations"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"),
        .package(name: "TelegramHelpers", path: "../TelegramHelpers"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(
            name: "LocalAnimationsCore",
            dependencies: [
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .target(
            name: "LocalAnimations",
            dependencies: [
                "LocalAnimationsCore",
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer", condition: nil),
                .product(name: "TelegramHelpers", package: "TelegramHelpers"),
                .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ],
            path: "Sources/LocalAnimations",
            resources: [.copy("Resources/remote_animations.json")]),
        .testTarget(
            name: "LocalAnimationsCoreTests",
            dependencies: ["LocalAnimationsCore"]),
        .testTarget(
            name: "LocalAnimationsTests",
            dependencies: [
                "LocalAnimations",
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Tests/LocalAnimationsTests"),
    ]
)
