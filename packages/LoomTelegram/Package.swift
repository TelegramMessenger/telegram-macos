// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LoomTelegram",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomTelegram", targets: ["LoomTelegram"]),
        .executable(name: "loomc-telegram", targets: ["loomc-telegram"]),
        .executable(name: "loom-screens", targets: ["loom-screens"]),
        .plugin(name: "LoomScreensPlugin", targets: ["LoomScreensPlugin"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(path: "../LoomDeveloperBridge"),
    ],
    targets: [
        .target(
            name: "LoomTelegram",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
            ],
            resources: [.copy("Resources/prelude.loom"), .copy("Resources/prelude.md"), .copy("Resources/design.md")]),
        .executableTarget(
            name: "loomc-telegram",
            dependencies: [
                "LoomTelegram",
                .product(name: "LoomDeveloperClient", package: "LoomDeveloperBridge"),
                .product(name: "LoomCommandLine", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
            ]),
        .executableTarget(
            name: "loom-screens",
            dependencies: [
                "LoomTelegram",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
            ]),
        .plugin(
            name: "LoomScreensPlugin",
            capability: .buildTool(),
            dependencies: ["loom-screens"]),
        .testTarget(
            name: "LoomTelegramTests",
            dependencies: [
                "LoomTelegram",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTools", package: "Loom"),
            ]),
        .testTarget(
            name: "LoomTelegramUITests",
            dependencies: [
                "LoomTelegram",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomGalleryDemos", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTools", package: "Loom"),
                .product(name: "LoomAudio", package: "Loom"),
                .product(name: "LoomAudioPayload", package: "Loom"),
                .product(name: "Loom2D", package: "Loom"),
                .product(name: "Loom3D", package: "Loom"),
            ]),
    ]
)
