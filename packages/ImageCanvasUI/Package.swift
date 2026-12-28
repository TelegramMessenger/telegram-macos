// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
let macPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "LoomAppKit", path: "../LoomAppKit")]
let macTests: [Target.Dependency] = portableOnly ? [] : [
    .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
    .product(name: "MediaDecodeServer", package: "MediaDecodeXPC"), "MediaDecodeXPC",
]
let macTestFiles = ["EditImageCanvasWebmTests.swift", "EditVideoMediaTests.swift", "EditVideoStreamingWriterTests.swift", "VideoEditorSpaceKeyTests.swift"]

let package: Package
if !portableOnly || hasEngine {
package = Package(
    name: "ImageCanvasUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ImageCanvasUI", targets: ["ImageCanvasUI"]),
    ],
    dependencies: [
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "SharedCore", path: "../SharedCore"), .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"), .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"), .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "TelegramContext", path: "../TelegramContext"), .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"),
        .package(name: "InputDataUI", path: "../InputDataUI"), .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"), .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "Loom", path: "../Loom"), .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ] + macPackages,
    targets: [
        .target(name: "CanvasMetrics", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "CanvasMetricsTests", dependencies: ["CanvasMetrics"]),
        .target(name: "PhotoEditing", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "PhotoEditingTests", dependencies: ["PhotoEditing"]),
        .target(
            name: "ImageCanvasUI",
            dependencies: [
                "CanvasMetrics", "PhotoEditing", "AppAnalytics", "SharedCore", "TelegramTheme", "TelegramMediaImages",
                "TelegramMedia", "LottiePlayer", "MediaDecodeXPC", "TelegramContext", "OnDeviceSpeech", "InputDataUI",
                "LoomTelegram",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/ImageCanvasUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ImageCanvasUITests",
            dependencies: [
                "DocumentXPC", "ImageCanvasUI", "LottiePlayer", "PhotoEditing", "TelegramMedia", "SharedCore", "TelegramTheme", "TelegramContext", "InputDataUI", "LoomTelegram",
                .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "PlatformTestSupport", package: "PlatformServices"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ] + macTests, exclude: portableOnly ? macTestFiles : []),
    ]
)
} else {
package = Package(name: "ImageCanvasUI", dependencies: [.package(name: "TelegramRust", path: "../TelegramRust")], targets: [
    .target(name: "CanvasMetrics", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
    .testTarget(name: "CanvasMetricsTests", dependencies: ["CanvasMetrics"]),
    .target(name: "PhotoEditing", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
    .testTarget(name: "PhotoEditingTests", dependencies: ["PhotoEditing"]),
])
}
