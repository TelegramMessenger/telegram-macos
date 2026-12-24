// swift-tools-version:5.5

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
    package = Package(
        name: "LocalAnimations",
        products: [
            .library(name: "LocalAnimationsCore", targets: ["LocalAnimationsCore"]),
        ],
        dependencies: [
            .package(name: "BoundedInflate", path: "../BoundedInflate"),
        ],
        targets: [
            .target(
                name: "LocalAnimationsCore",
                dependencies: [
                    .product(name: "ContentDigest", package: "BoundedInflate"),
                ],
                path: "Sources/LocalAnimationsCore"),
            .testTarget(
                name: "LocalAnimationsCoreTests",
                dependencies: ["LocalAnimationsCore"],
                path: "Tests/LocalAnimationsCoreTests"),
        ]
    )
} else {
    package = Package(
        name: "LocalAnimations",
        platforms: [.macOS(.v10_13)],
        products: [
            .library(name: "LocalAnimationsCore", targets: ["LocalAnimationsCore"]),
            .library(name: "LocalAnimations", targets: ["LocalAnimations"]),
        ],
        dependencies: [
            .package(name: "BoundedInflate", path: "../BoundedInflate"),
            .package(name: "Loom", path: "../Loom"),
            .package(name: "SharedCore", path: "../SharedCore"),
            .package(name: "LottiePlayer", path: "../LottiePlayer"),
            .package(name: "TelegramUtils", path: "../TelegramUtils"),
            .package(name: "TelegramContext", path: "../TelegramContext"),
            .package(name: "TelegramTheme", path: "../TelegramTheme"),
        ],
        targets: [
            .target(
                name: "LocalAnimationsCore",
                dependencies: [
                    .product(name: "ContentDigest", package: "BoundedInflate"),
                ],
                path: "Sources/LocalAnimationsCore"),
            .target(
                name: "LocalAnimations",
                dependencies: [
                    "LocalAnimationsCore",
                    .product(name: "LoomCore", package: "Loom"),
                    .product(name: "LoomUI", package: "Loom"),
                    .product(name: "SharedCore", package: "SharedCore"),
                    .product(name: "LottiePlayer", package: "LottiePlayer", condition: nil),
                    .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil),
                    .product(name: "TelegramContext", package: "TelegramContext", condition: nil),
                    .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                ],
                path: "Sources/LocalAnimations",
                resources: [.copy("Resources/remote_animations.json")]),
            .testTarget(
                name: "LocalAnimationsCoreTests",
                dependencies: ["LocalAnimationsCore"],
                path: "Tests/LocalAnimationsCoreTests"),
            .testTarget(
                name: "LocalAnimationsTests",
                dependencies: ["LocalAnimations"],
                path: "Tests/LocalAnimationsTests"),
        ]
    )
}
