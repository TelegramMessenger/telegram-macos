// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
package = Package(
    name: "StatisticsUI",
    dependencies: [.package(path: "../Loom")],
    targets: [
        .target(name: "StatisticsUI", dependencies: [.product(name: "LoomCore", package: "Loom")],
                path: "Sources/StatisticsUI/Charts"),
        .testTarget(name: "StatisticsUITests", dependencies: ["StatisticsUI", .product(name: "LoomCore", package: "Loom")],
                    path: "Tests/StatisticsUITests/Charts"),
    ]
)
} else {
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("ChatModeTypes", "../ChatModeTypes"),
]

package = Package(
    name: "StatisticsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "StatisticsUI", targets: ["StatisticsUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "StatisticsUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/StatisticsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "StatisticsUITests",
            dependencies: [
                "StatisticsUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ]),
    ]
)
}
