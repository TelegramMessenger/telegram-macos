// swift-tools-version:5.9

import PackageDescription

let lottieHookTargets: [Target] = [
    .target(name: "LottieRenderHooks"),
    .testTarget(name: "LottieRenderHooksTests", dependencies: ["LottieRenderHooks"]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
package = Package(
    name: "FeatureNavigation",
    products: [.library(name: "LottieRenderHooks", targets: ["LottieRenderHooks"])],
    targets: lottieHookTargets
)
} else {
package = Package(
    name: "FeatureNavigation",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "FeatureNavigation", targets: ["FeatureNavigation"]),
        .library(name: "LottieRenderHooks", targets: ["LottieRenderHooks"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: lottieHookTargets + [
        .target(name: "FeatureNavigation", dependencies: [
            "LottieRenderHooks",
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "AppAnalytics", package: "AppAnalytics"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
        ]),
        .testTarget(name: "FeatureNavigationTests", dependencies: [
            "FeatureNavigation",
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "AppAnalytics", package: "AppAnalytics"),
            .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
        ])
    ]
)
}
