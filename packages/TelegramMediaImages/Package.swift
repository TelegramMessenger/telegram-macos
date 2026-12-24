// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package = Package(
    name: "TelegramMediaImages",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [
        .library(name: "TelegramMediaImages", targets: ["TelegramMediaImages"]),
    ],
    dependencies: portableOnly ? [] : [
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "Loom", path: "../Loom"),
    ],
    targets: [
        .target(name: "ImageBoxBlur"),
        .testTarget(name: "ImageBoxBlurTests", dependencies: ["ImageBoxBlur"]),
        .target(name: "VideoThumbnailTiming"),
        .testTarget(name: "VideoThumbnailTimingTests", dependencies: ["VideoThumbnailTiming"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "TelegramMediaImages",
            dependencies: [
                "ImageBoxBlur",
                "VideoThumbnailTiming",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/TelegramMediaImages"),
        .testTarget(
            name: "TelegramMediaImagesTests",
            dependencies: [
                "TelegramMediaImages",
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ]),
    ])
)
