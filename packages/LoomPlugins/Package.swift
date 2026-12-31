// swift-tools-version: 5.9
import PackageDescription

let core: [Target] = [
    .target(name: "LoomPluginsCore", dependencies: [
        .product(name: "LoomApp", package: "Loom"),
        .product(name: "BoundedInflate", package: "BoundedInflate"),
        .product(name: "ContentDigest", package: "BoundedInflate"),
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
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
        .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
        .product(name: "TelegramRust", package: "TelegramRust")
    ]),
    .target(name: "LoomPluginsTestSupport", dependencies: [
        "LoomPluginsCore",
        .product(name: "LoomAudioPayload", package: "Loom"),
        .product(name: "LoomAssetCore", package: "Loom")
    ], path: "Tests/LoomPluginsTestSupport"),
    .testTarget(name: "LoomPluginsCoreTests", dependencies: [
        .product(name: "LoomApp", package: "Loom"),
        "LoomPluginsCore",
        "LoomPluginsTestSupport",
        .product(name: "ContentDigest", package: "BoundedInflate"),
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "LoomAssetClient", package: "Loom"),
        .product(name: "LoomAssetCore", package: "Loom"),
        .product(name: "LoomAssetHelper", package: "LoomCompilerXPC"),
        .product(name: "LoomAssetWire", package: "Loom"),
        .product(name: "LoomCompiler", package: "Loom"),
        .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
        .product(name: "LoomUI", package: "Loom")
    ])
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let windowsStack: LinkerSetting = .unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))
let macTests = ["PluginHapticTests.swift", "PluginSocketTransportTests.swift"]
let macTestDependencies: [Target.Dependency] = [
    .product(name: "LoomCMSHelperServer", package: "LoomCompilerXPC"),
    .product(name: "PlatformMac", package: "PlatformMac")
]

let package = Package(
    name: "LoomPlugins",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomPlugins", targets: ["LoomPlugins"]),
        .executable(name: "loom-plugin-publish", targets: ["LoomPluginPublish"])
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "PlatformIsolation", path: "../PlatformIsolation"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(path: "../Loom"),
        .package(path: "../LoomTelegram"),
        .package(name: "LoomCompilerXPC", path: "../LoomCompilerXPC"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(path: "../LoomStore"),
        .package(path: "../TelegramXPC"),
        .package(name: "TelegramRust", path: "../TelegramRust")
    ] + [portableOnly ? .package(name: "Strings", path: "../Strings") : .package(name: "PlatformMac", path: "../PlatformMac")],
    targets: core + [
        .target(name: "LoomPlugins", dependencies: [
            .product(name: "LoomApp", package: "Loom"),
            "LoomPluginsCore",
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "Loom3D", package: "Loom"),
            .product(name: "LoomAssetWire", package: "Loom"),
            .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomTelegramAddons", package: "LoomCompilerXPC"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomStore", package: "LoomStore"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"), .product(name: "TelegramRust", package: "TelegramRust")
        ] + [portableOnly ? .product(name: "Colors", package: "Strings") : .product(name: "PlatformMac", package: "PlatformMac", condition: .when(platforms: [.macOS]))], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(name: "LoomPluginPublishing", dependencies: [
            "LoomPlugins",
            .product(name: "ContentDigest", package: "BoundedInflate"),
            .product(name: "LoomAssetCore", package: "Loom"),
            .product(name: "LoomGLTF", package: "Loom"),
            .product(name: "LoomModelPayload", package: "Loom"),
            .product(name: "AudioDecodeHelperCore", package: "TelegramXPC", condition: .when(platforms: [.linux, .windows, .android])),
            .product(name: "AudioDecodeServer", package: "TelegramXPC", condition: .when(platforms: [.macOS]))
        ]),
        .executableTarget(name: "LoomPluginPublish", dependencies: ["LoomPluginPublishing"], linkerSettings: [windowsStack]),
        .testTarget(name: "LoomPluginsTests", dependencies: [
            .product(name: "LoomApp", package: "Loom"),
            .product(name: "ContentDigest", package: "BoundedInflate"),
            "LoomPlugins",
            "LoomPluginsCore",
            "LoomPluginsTestSupport",
            "LoomPluginPublishing",
            .product(name: "LoomAssetHelper", package: "LoomCompilerXPC"),
            .product(name: "LoomCMSVerifierServer", package: "Loom"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
            .product(name: "LoomAssetCore", package: "Loom"),
            .product(name: "LoomAssetWire", package: "Loom"),
            .product(name: "LoomModelPayload", package: "Loom"),
            .product(name: "LoomAudioPayload", package: "Loom"),
            .product(name: "LoomAudio", package: "Loom"),
            .product(name: "Loom3D", package: "Loom")
        ] + (portableOnly ? [] : macTestDependencies), exclude: portableOnly ? macTests : [], linkerSettings: [windowsStack])
    ]
)
