// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("BasicAlerts", "../BasicAlerts"),
    ("LockdownDialogs", "../LockdownDialogs"),
    ("SharedCore", "../SharedCore"),
]

let package = Package(
    name: "CrashRecoveryUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CrashRecoveryUI", targets: ["CrashRecoveryUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "CrashSignalMarker",
            path: "Sources/CrashSignalMarker"),
        .target(
            name: "CrashRecoveryUI",
            dependencies: [
                "CrashSignalMarker",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/CrashRecoveryUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(
            name: "CrashSignalMarkerTestSupport",
            dependencies: ["CrashSignalMarker"],
            path: "Tests/CrashSignalMarkerTestSupport"),
        .testTarget(
            name: "CrashRecoveryUITests",
            dependencies: ["CrashRecoveryUI", "CrashSignalMarkerTestSupport"],
            path: "Tests/CrashRecoveryUITests"),
    ]
)
