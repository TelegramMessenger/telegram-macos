// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let charts: [Target.Dependency] = ["SharedCore", .product(name: "LoomCore", package: "Loom")]

let package: Package
if portableOnly {
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
package = Package(
    name: "StatisticsUI",
    dependencies: [.package(path: "../Loom")] + (hasEngine ? [.package(path: "../SharedCore")] : []),
    targets: [
        .target(name: "StatisticsCharts", dependencies: hasEngine ? charts : Array(charts.dropFirst()), exclude: hasEngine ? [] : ["StatisticsLoomCharts.swift"]),
        .testTarget(name: "StatisticsChartsTests", dependencies: ["StatisticsCharts"] + (hasEngine ? charts : Array(charts.dropFirst())),
                    exclude: hasEngine ? [] : ["StatisticsLoomChartsTests.swift"]),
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
        .target(name: "StatisticsCharts", dependencies: charts),
        .testTarget(name: "StatisticsChartsTests", dependencies: ["StatisticsCharts"] + charts),
        .target(
            name: "StatisticsUI",
            dependencies: [
                "StatisticsCharts",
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
