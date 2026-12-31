// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""

let package: Package
if portableOnly && engine.isEmpty {
package = Package(
    name: "AvatarEditorUI",
    products: [.library(name: "AvatarEditorUI", targets: ["AvatarEditorUI"])],
    dependencies: [.package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"), .package(name: "TelegramRust", path: "../TelegramRust")],
    targets: [
        .target(name: "AvatarEditorUI", dependencies: [.product(name: "LoomApp", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"), .product(name: "TelegramRust", package: "TelegramRust")], path: "Sources/AvatarEditorUI/FrameSequence"),
        .testTarget(name: "AvatarEditorUITests", dependencies: ["AvatarEditorUI", .product(name: "PlatformServices", package: "PlatformServices")], path: "Tests/AvatarEditorUITests/FrameSequence"),
    ]
)
} else {
let macOnlyTests = ["AvatarBackgroundTests.swift", "AvatarVideoExportTests.swift"]
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("InputDataUI", "../InputDataUI"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("LottiePlayer", "../LottiePlayer"),
    ("MediaDecodeXPC", "../MediaDecodeXPC"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramRust", "../TelegramRust"),
]
let macPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "LoomAppKit", path: "../LoomAppKit")]
let macTests: [Target.Dependency] = portableOnly ? [] : [.product(name: "LoomAppKit", package: "LoomAppKit")]

package = Package(
    name: "AvatarEditorUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AvatarEditorUI", targets: ["AvatarEditorUI"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
    ] + macPackages + [
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "AvatarEditorUI",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/AvatarEditorUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "AvatarEditorUITests", dependencies: [
            "AvatarEditorUI",
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SharedCore", package: "SharedCore"),
        ] + macTests, exclude: portableOnly ? macOnlyTests : []),
    ]
)
}
