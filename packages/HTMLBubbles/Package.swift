// swift-tools-version:5.9

import PackageDescription
import Foundation

let mozjpegLibraryPath = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../core-xprojects/Mozjpeg/build").standardized.path

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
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
        .package(name: "WidgetRenderXPC", path: "../WidgetRenderXPC"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "Loom", path: "../Loom"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "HTMLBubbles",
            dependencies: [
                .product(name: "WidgetSandbox", package: "WidgetSandbox", condition: nil),
                .product(name: "WidgetRenderXPC", package: "WidgetRenderXPC", condition: nil),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomCore", package: "Loom", condition: nil),
                .product(name: "LoomAssetClient", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/HTMLBubbles",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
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
                .product(name: "SharedCore", package: "SharedCore"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Tests/HTMLBubblesTests",
            exclude: ["Fixtures"],
            linkerSettings: [.unsafeFlags(["-L" + mozjpegLibraryPath, "-ljpeg"])]),
    ]
)
