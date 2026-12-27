// swift-tools-version:5.9
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1" && (Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
#else
let portableOnly = true
#endif

let package = Package(
    name: "Svg",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "Svg", targets: ["Svg"]),
        .library(name: "SvgPlayback", targets: ["SvgPlayback"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ] + (portableOnly ? [] : [
        .package(name: "PlatformMac", path: "../PlatformMac"),
    ]),
    targets: [
        .target(name: "Svg", dependencies: [
            "SvgPlayback",
            .product(name: "PathRaster", package: "PlatformServices"),
            .product(name: "TelegramRust", package: "TelegramRust"),
        ] + (portableOnly ? [] : [
            .product(name: "PlatformRasterMac", package: "PlatformMac", condition: .when(platforms: [.macOS])),
        ])),
        .testTarget(name: "SvgTests", dependencies: ["Svg", "SvgPlayback"]),
        .target(name: "SvgPlayback", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "SvgPlaybackTests", dependencies: ["SvgPlayback"]),
    ]
)
