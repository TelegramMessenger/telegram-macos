// swift-tools-version:5.9

import PackageDescription

let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let packages = ["ApiCredentials", "AppWiring", "AuthUI", "FeatureNavigation", "InputDataUI", "InputTextView", "LocalAnimations", "LoomAppKit", "LoomTelegram", "LoomTelegramAPI", "LottiePlayer", "OnDeviceSpeech", "PlatformIsolation", "SettingsUI", "SharedCore", "TelegramContext", "TelegramCoreBackend", "TelegramHelpers", "TelegramMedia", "TelegramMediaImages", "TelegramTheme", "TelegramUtils"]

let shared = ["AvatarEditorUI", "ChatCore", "ChatHistoryModel", "ChatInputPanel", "ChatListUI", "ChatModeTypes", "ChatUI", "InstantPageRendering", "MediaRecorder", "SceneEffects"]

#if os(Linux)
let screens = shared + ["ChannelSettingsUI", "ImageCanvasUI", "InstantPageUI", "InviteLinksUI"]
let services: [Target.Dependency] = [.product(name: "PlatformLinux", package: "PlatformServices")]
let link = ["-rpath=$ORIGIN", "-rpath=" + hostLibrary]
#elseif os(Windows)
let screens = shared
let services: [Target.Dependency] = [.product(name: "PlatformWindows", package: "PlatformServices")]
let manifest = Context.packageDirectory + "/../Loom/Devkit/desktop/windows/LoomDesktop.exe.manifest"
let link = ["/STACK:8388608", "/SUBSYSTEM:WINDOWS", "/ENTRY:mainCRTStartup", "/MANIFEST:EMBED", "/MANIFESTUAC:NO", "/MANIFESTINPUT:" + manifest]
#else
let screens = shared
let services: [Target.Dependency] = []
let link: [String] = []
#endif

#if os(Windows)
let platformPackages: [Package.Dependency] = []
let platform: [Target.Dependency] = services + [.product(name: "IsolatedProcess", package: "PlatformIsolation")]
let linuxTests = ["LottieHooksTests.swift", "PictureHelperTests.swift"]
#else
let platformPackages: [Package.Dependency] = [.package(name: "LinuxServices", path: "../LinuxServices")]
let platform: [Target.Dependency] = [.product(name: "LinuxServices", package: "LinuxServices")]
let linuxTests: [String] = []
#endif

let dependencies: [Package.Dependency] = [.package(name: "Loom", path: "../Loom"), .package(name: "LoomDesktop", path: "../Loom/Devkit/desktop"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramEngine", path: engine)]
let features: [Package.Dependency] = (screens + packages).map { .package(name: $0, path: "../" + $0) }
let linkerFlags: [String] = link.flatMap { ["-Xlinker", $0] }

let package = Package(
    name: "TelegramHost",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TelegramStart", targets: ["TelegramStart"]),
        .executable(name: "Telegram", targets: ["TelegramDesktop"]),
    ],
    dependencies: dependencies + features + platformPackages,
    targets: [
        .target(name: "TelegramStart", dependencies: [
            .product(name: "ApiCredentials", package: "ApiCredentials"),
            .product(name: "AppWiring", package: "AppWiring"),
            .product(name: "AuthUI", package: "AuthUI"),
            .product(name: "ClientNative", package: "TelegramEngine"),
            .product(name: "EncryptionProvider", package: "TelegramEngine"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "LocalAnimations", package: "LocalAnimations"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LottiePlayer", package: "LottiePlayer"),
            .product(name: "MTProtoRustEngine", package: "TelegramEngine"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SettingsUI", package: "SettingsUI"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramHelpers", package: "TelegramHelpers"),
            .product(name: "TelegramMedia", package: "TelegramMedia"),
            .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
            .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "WindowChrome", package: "LoomAppKit"),
        ] + screens.map { .product(name: $0, package: $0) } + services),
        .executableTarget(name: "TelegramDesktop", dependencies: ["TelegramStart", .product(name: "LoomCore", package: "Loom"), .product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "PlatformServices", package: "PlatformServices")] + platform,
                          linkerSettings: [.unsafeFlags(linkerFlags, .when(platforms: [.linux, .windows]))]),
        .testTarget(name: "TelegramTests", dependencies: [
            "TelegramStart",
            .product(name: "ApiCredentials", package: "ApiCredentials"),
            .product(name: "AppWiring", package: "AppWiring"),
            .product(name: "ChatCore", package: "ChatCore"),
            .product(name: "ChatHistoryModel", package: "ChatHistoryModel"),
            .product(name: "ChatInputPanel", package: "ChatInputPanel"),
            .product(name: "ChatUI", package: "ChatUI"),
            .product(name: "FeatureNavigation", package: "FeatureNavigation"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "InputTextView", package: "InputTextView"),
            .product(name: "IsolatedProcess", package: "PlatformIsolation"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LottiePlayer", package: "LottiePlayer"),
            .product(name: "MediaRecorder", package: "MediaRecorder"),
            .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramHelpers", package: "TelegramHelpers"),
            .product(name: "TelegramMedia", package: "TelegramMedia"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
        ] + platform, exclude: linuxTests),
    ]
)
