// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly {

let pagingModules: [Target.Dependency] = [.product(name: "SharedCore", package: "SharedCore")]

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("AppAnalytics", "../AppAnalytics"),
]

package = Package(
    name: "PeerMediaUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PeerMediaUI", targets: ["PeerMediaUI"]),
        .library(name: "PeerMediaPaging", targets: ["PeerMediaPaging"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "PeerMediaPaging", dependencies: pagingModules),
        .testTarget(name: "PeerMediaPagingTests", dependencies: ["PeerMediaPaging"] + pagingModules),
        .target(name: "SharedMediaRows", dependencies: ["SharedCore", .product(name: "LoomCore", package: "Loom")]),
        .testTarget(name: "SharedMediaRowsTests", dependencies: ["SharedMediaRows", "SharedCore", .product(name: "LoomCore", package: "Loom")]),
        .target(
            name: "PeerMediaUI",
            dependencies: [
                "PeerMediaPaging", "SharedMediaRows",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PeerMediaUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PeerMediaUITests",
            dependencies: [
                "PeerMediaUI",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
                .product(name: "ChatHistoryModel", package: "ChatHistoryModel", condition: nil),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
            ],
            path: "Tests/PeerMediaUITests"),
    ]
)
} else {
    let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
    if engine.isEmpty {
        FileHandle.standardError.write(Data("TELEGRAM_ENGINE is not set: run tools/engine/stage.py <folder> and set it to the absolute path of that folder\n".utf8))
        exit(1)
    }
    let engineModules = ["Postbox", "SwiftSignalKit", "TelegramCore"].map { Target.Dependency.product(name: $0, package: "TelegramEngine") }
    package = Package(
        name: "PeerMediaUI",
        products: [.library(name: "PeerMediaPaging", targets: ["PeerMediaPaging"])],
        dependencies: [.package(path: "../Loom"), .package(name: "TelegramEngine", path: engine)],
        targets: [
            .target(name: "PeerMediaPaging", dependencies: engineModules),
            .testTarget(name: "PeerMediaPagingTests", dependencies: ["PeerMediaPaging"] + engineModules),
            .target(name: "SharedMediaRows", dependencies: engineModules + [.product(name: "LoomCore", package: "Loom")]),
            .testTarget(name: "SharedMediaRowsTests", dependencies: ["SharedMediaRows"] + engineModules + [.product(name: "LoomCore", package: "Loom")]),
        ]
    )
}
