// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let mozjpegLibraryPath = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../core-xprojects/Mozjpeg/build").standardized.path

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("HostedRows", "../HostedRows"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramTheme", "../TelegramTheme"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("LockdownMode", "../LockdownMode"),
]

let package = Package(
    name: "HTMLBubbles",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [
        .library(name: "HTMLBubbles", targets: ["HTMLBubbles"]),
    ],
    dependencies: portableOnly ? [] : [
        .package(name: "twidget", path: "../../third-party/twidget"),
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "WidgetRenderXPC", path: "../WidgetRenderXPC"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "Loom", path: "../Loom"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "HTMLBubblePolicy"),
        .testTarget(name: "HTMLBubblePolicyTests", dependencies: ["HTMLBubblePolicy"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "HTMLBubbles",
            dependencies: [
                "HTMLBubblePolicy",
                .product(name: "WidgetSandbox", package: "WidgetSandbox", condition: nil),
                .product(name: "WidgetRenderXPC", package: "WidgetRenderXPC", condition: nil),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomCore", package: "Loom", condition: nil),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/HTMLBubbles",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "HTMLBubblesTests",
            dependencies: [
                "HTMLBubbles",
                "HTMLBubblePolicy",
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "WidgetRenderContract", package: "WidgetRenderXPC"),
                .product(name: "WidgetRenderServer", package: "WidgetRenderXPC", condition: nil),
                .product(name: "LiteHTML", package: "twidget", condition: nil),
                .product(name: "TwidgetRenderer", package: "twidget", condition: nil),
                .product(name: "WidgetSandboxNova", package: "WidgetSandbox", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "SharedCore", package: "SharedCore"), .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Tests/HTMLBubblesTests",
            exclude: ["Fixtures"],
            linkerSettings: [.unsafeFlags(["-L" + mozjpegLibraryPath, "-ljpeg"])]),
    ])
)
