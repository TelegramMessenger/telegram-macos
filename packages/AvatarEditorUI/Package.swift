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
    name: "AvatarEditorUI",
    products: [.library(name: "AvatarEditorUI", targets: ["AvatarEditorUI"])],
    targets: [
        .target(name: "AvatarEditorUI", path: "Sources/AvatarEditorUI/FrameSequence"),
        .testTarget(name: "AvatarEditorUITests", dependencies: ["AvatarEditorUI"], path: "Tests/AvatarEditorUITests/FrameSequence"),
    ]
)
} else {
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("LoomAppKit", "../LoomAppKit"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("LottiePlayer", "../LottiePlayer"),
    ("MediaDecodeXPC", "../MediaDecodeXPC"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMedia", "../TelegramMedia"),
]

package = Package(
    name: "AvatarEditorUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AvatarEditorUI", targets: ["AvatarEditorUI"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "AvatarEditorUI",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomGeometry", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/AvatarEditorUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "AvatarEditorUITests", dependencies: [
            "AvatarEditorUI",
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "LoomAppKit", package: "LoomAppKit"),
            .product(name: "LoomGeometry", package: "Loom"),
        ]),
    ]
)
}
