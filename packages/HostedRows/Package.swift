// swift-tools-version:5.9

import PackageDescription

let hostedRowTargets: [Target] = [
    .target(name: "HostedRowRules"),
    .testTarget(name: "HostedRowRulesTests", dependencies: ["HostedRowRules"]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
package = Package(
    name: "HostedRows",
    products: [.library(name: "HostedRowRules", targets: ["HostedRowRules"])],
    targets: hostedRowTargets
)
} else {
package = Package(
    name: "HostedRows",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "HostedRows", targets: ["HostedRows"]),
        .library(name: "HostedRowRules", targets: ["HostedRowRules"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
    ],
    targets: hostedRowTargets + [
        .target(
            name: "HostedRows",
            dependencies: [
                "HostedRowRules",
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
            ],
            path: "Sources/HostedRows",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "HostedRowsTests",
            dependencies: [
                "HostedRows",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
            ]),
    ]
)
}
