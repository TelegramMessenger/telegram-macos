// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LoomPlugins",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomPlugins", targets: ["LoomPlugins"]),
        .executable(name: "loom-plugin-publish", targets: ["LoomPluginPublish"])
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(path: "../Loom"),
        .package(path: "../LoomTelegram"),
        .package(path: "../LoomCompilerXPC"),
        .package(path: "../LoomStore"),
        .package(path: "../LoomTelegramAPI"),
        .package(path: "../TelegramXPC")
    ],
    targets: [
        .target(name: "LoomPlugins", dependencies: [
            .product(name: "ContentDigest", package: "BoundedInflate"),
            .product(name: "IsolatedXPC", package: "PlatformMac"),
            .product(name: "PlatformMac", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "Loom3D", package: "Loom"),
            .product(name: "LoomAssetClient", package: "Loom"),
            .product(name: "LoomAssetWire", package: "Loom"),
            .product(name: "LoomAssetHelper", package: "LoomCompilerXPC"),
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
        .target(name: "LoomPluginPublishing", dependencies: [
            "LoomPlugins",
            .product(name: "ContentDigest", package: "BoundedInflate"),
            .product(name: "LoomAssetServer", package: "Loom"),
            .product(name: "LoomGLTF", package: "Loom"),
            .product(name: "LoomModelPayload", package: "Loom"),
            .product(name: "AudioDecodeServer", package: "TelegramXPC")
        ]),
        .executableTarget(name: "LoomPluginPublish", dependencies: ["LoomPluginPublishing"]),
        .testTarget(name: "LoomPluginsTests", dependencies: [
            .product(name: "ContentDigest", package: "BoundedInflate"),
            "LoomPlugins",
            "LoomPluginPublishing",
            .product(name: "LoomAssetHelper", package: "LoomCompilerXPC"),
            .product(name: "LoomCMSHelperServer", package: "LoomCompilerXPC"),
            .product(name: "LoomCMSVerifierServer", package: "Loom"),
            .product(name: "PlatformMac", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices"),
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
