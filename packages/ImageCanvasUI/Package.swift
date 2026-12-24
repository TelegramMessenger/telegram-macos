// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly {
package = Package(
    name: "ImageCanvasUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ImageCanvasUI", targets: ["ImageCanvasUI"]),
    ],
    dependencies: [
        .package(name: "FFMpegBinding", path: "../../submodules/telegram-ios/submodules/FFMpegBinding"), .package(name: "AppAnalytics", path: "../AppAnalytics"),
        .package(name: "SharedCore", path: "../SharedCore"), .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramMediaImages", path: "../TelegramMediaImages"), .package(name: "TelegramMedia", path: "../TelegramMedia"),
        .package(name: "LottiePlayer", path: "../LottiePlayer"), .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "TelegramContext", path: "../TelegramContext"), .package(name: "OnDeviceSpeech", path: "../OnDeviceSpeech"),
        .package(name: "InputDataUI", path: "../InputDataUI"), .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
        .package(name: "Loom", path: "../Loom"), .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(name: "CanvasMetrics"),
        .testTarget(name: "CanvasMetricsTests", dependencies: ["CanvasMetrics"]),
        .target(name: "PhotoEditing"),
        .testTarget(name: "PhotoEditingTests", dependencies: ["PhotoEditing"]),
        .target(
            name: "ImageCanvasUI",
            dependencies: [
                "CanvasMetrics", "PhotoEditing", "FFMpegBinding", "AppAnalytics", "SharedCore", "TelegramTheme", "TelegramMediaImages",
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
                "ImageCanvasUI", "PhotoEditing", "TelegramMedia", "SharedCore", "TelegramTheme", "TelegramContext", "InputDataUI", "LoomTelegram",
                .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
                .product(name: "MediaDecodeServer", package: "MediaDecodeXPC"), "MediaDecodeXPC", .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ]),
    ]
)
} else {
package = Package(name: "ImageCanvasUI", targets: [
    .target(name: "CanvasMetrics"),
    .testTarget(name: "CanvasMetricsTests", dependencies: ["CanvasMetrics"]),
    .target(name: "PhotoEditing"),
    .testTarget(name: "PhotoEditingTests", dependencies: ["PhotoEditing"]),
])
}
