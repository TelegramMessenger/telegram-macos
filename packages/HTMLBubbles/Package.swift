// swift-tools-version:5.5

import PackageDescription
import Foundation

let mozjpegLibraryPath = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../core-xprojects/Mozjpeg/build").standardized.path

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HostedRows", "../HostedRows"),
    ("TelegramTheme", "../TelegramTheme"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("LockdownMode", "../LockdownMode"),
]

let package = Package(
    name: "HTMLBubbles",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "HTMLBubbles", targets: ["HTMLBubbles"]),
    ],
    dependencies: [
        .package(name: "twidget", path: "../../third-party/twidget"),
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
        .package(name: "WidgetEngineXPC", path: "../WidgetEngineXPC"),
        .package(name: "WidgetRenderXPC", path: "../WidgetRenderXPC"),
        .package(name: "Loom", path: "../Loom"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "HTMLBubbles",
            dependencies: [
                .product(name: "WidgetSandbox", package: "WidgetSandbox", condition: nil),
                .product(name: "WidgetEngineXPC", package: "WidgetEngineXPC"),
                .product(name: "WidgetRenderXPC", package: "WidgetRenderXPC", condition: nil),
                .product(name: "LoomCore", package: "Loom", condition: nil),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/HTMLBubbles"),
        .testTarget(
            name: "HTMLBubblesTests",
            dependencies: [
                "HTMLBubbles",
                .product(name: "LockdownMode", package: "LockdownMode"),
                .product(name: "WidgetRenderServer", package: "WidgetRenderXPC", condition: nil),
                .product(name: "LiteHTML", package: "twidget", condition: nil),
                .product(name: "TwidgetRenderer", package: "twidget", condition: nil),
                .product(name: "WidgetSandboxNova", package: "WidgetSandbox", condition: nil),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Tests/HTMLBubblesTests",
            exclude: ["Fixtures"],
            linkerSettings: [.unsafeFlags(["-L" + mozjpegLibraryPath, "-ljpeg"])]),
    ]
)
