// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let standalone = portableOnly && (Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
let rust = Package.Dependency.package(name: "TelegramRust", path: "../TelegramRust")
let macPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "PlatformMac", path: "../PlatformMac")]
let macTests: [Target.Dependency] = portableOnly ? [] : [.product(name: "PlatformMac", package: "PlatformMac")]

let package = Package(
    name: "TelegramMediaImages",
    platforms: [.macOS(.v10_13)],
    products: standalone ? [] : [
        .library(name: "TelegramMediaImages", targets: ["TelegramMediaImages"]),
    ],
    dependencies: [rust] + (standalone ? [] : macPackages + [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
        .package(name: "Loom", path: "../Loom"),
    ]),
    targets: [
        .target(name: "ImageBoxBlur", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "ImageBoxBlurTests", dependencies: ["ImageBoxBlur"]),
        .target(name: "VideoThumbnailTiming"),
        .testTarget(name: "VideoThumbnailTimingTests", dependencies: ["VideoThumbnailTiming"]),
    ] + (standalone ? [] : [
        .target(
            name: "TelegramMediaImages",
            dependencies: [
                "ImageBoxBlur",
                "VideoThumbnailTiming",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramRust", package: "TelegramRust"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
            ],
            path: "Sources/TelegramMediaImages"),
        .testTarget(
            name: "TelegramMediaImagesTests",
            dependencies: [
                "TelegramMediaImages",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ] + macTests, exclude: portableOnly ? ["BlurredImageTests.swift"] : []),
    ])
)
