// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LoomPlugins",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomPlugins", targets: ["LoomPlugins"]),
        .executable(name: "loom-plugin", targets: ["LoomPluginLab"]),
        .executable(name: "loom-plugin-publish", targets: ["LoomPluginPublish"])
    ],
    dependencies: [.package(path: "../Loom"), .package(path: "../LoomTelegram"), .package(path: "../LoomCompilerXPC"), .package(path: "../LoomStore"), .package(path: "../LoomTelegramAPI"), .package(path: "../AudioDecodeXPC")],
    targets: [
        .target(name: "LoomPlugins", dependencies: [
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "Loom3D", package: "Loom"),
            .product(name: "LoomAssetClient", package: "Loom"),
            .product(name: "LoomAssetWire", package: "Loom"),
            .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomTelegramAddons", package: "LoomCompilerXPC"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomModelPayload", package: "Loom"),
            .product(name: "LoomAudioPayload", package: "Loom"),
            .product(name: "LoomStore", package: "LoomStore"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI")
        ], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .executableTarget(name: "LoomPluginLab", dependencies: [
            "LoomPlugins", .product(name: "LoomCore", package: "Loom"),
            .product(name: "Loom2D", package: "Loom"),
            .product(name: "LoomAssetServer", package: "Loom"),
            .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomStore", package: "LoomStore"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI")
        ]),
        .target(name: "LoomPluginPublishing", dependencies: [
            "LoomPlugins",
            .product(name: "LoomAssetServer", package: "Loom"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomGLTF", package: "Loom"),
            .product(name: "LoomModelPayload", package: "Loom"),
            .product(name: "AudioDecodeCore", package: "AudioDecodeXPC"),
            .product(name: "AudioDecodeServer", package: "AudioDecodeXPC")
        ]),
        .executableTarget(name: "LoomPluginPublish", dependencies: ["LoomPluginPublishing"]),
        .testTarget(name: "LoomPluginsTests", dependencies: [
            "LoomPlugins",
            "LoomPluginPublishing",
            .product(name: "LoomCMSVerifierServer", package: "Loom"),
            .product(name: "LoomAssetServer", package: "Loom"),
            .product(name: "LoomAssetWire", package: "Loom"),
            .product(name: "LoomAssetClient", package: "Loom"),
            .product(name: "LoomModelPayload", package: "Loom"),
            .product(name: "LoomAudioPayload", package: "Loom"),
            .product(name: "LoomAudio", package: "Loom"),
            .product(name: "Loom3D", package: "Loom")
        ])
    ]
)
