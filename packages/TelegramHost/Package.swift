// swift-tools-version:5.9

import Foundation
import PackageDescription

let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let pictureHelper = FileManager.default.fileExists(atPath: Context.packageDirectory + "/../../core-xprojects/loom-media/build/libloom_media.a")
let packages = ["ApiCredentials", "AuthUI", "ImageDecodeXPC", "InputDataUI", "LinuxServices", "LoomAppKit", "LoomTelegram", "LoomTelegramAPI", "LocalAnimations", "LottiePlayer", "PlatformIsolation", "SettingsUI", "SharedCore", "TelegramContext", "TelegramCoreBackend", "TelegramHelpers", "TelegramMediaImages", "TelegramTheme", "TelegramUtils", "TelegramXPC"]

let screens = ["AvatarEditorUI", "PeerMediaUI", "TelegramMedia"]

#if os(Linux)
let linux: [Target.Dependency] = [.product(name: "PlatformLinux", package: "PlatformServices")]
#else
let linux: [Target.Dependency] = []
#endif

let package = Package(
    name: "TelegramHost",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TelegramStart", targets: ["TelegramStart"]),
        .executable(name: "Telegram", targets: ["TelegramLinux"]),
    ],
    dependencies: [.package(name: "Loom", path: "../Loom"), .package(name: "LoomDesktop", path: "../Loom/Devkit/desktop"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramEngine", path: engine)]
        + screens.map { .package(name: $0, path: "../" + $0) }
        + packages.map { .package(name: $0, path: "../" + $0) },
    targets: [
        .target(name: "TelegramStart", dependencies: [
            .product(name: "ApiCredentials", package: "ApiCredentials"),
            .product(name: "AuthUI", package: "AuthUI"),
            .product(name: "AvatarEditorUI", package: "AvatarEditorUI"),
            .product(name: "EncryptionProvider", package: "TelegramEngine"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "LocalAnimations", package: "LocalAnimations"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LottieRemoteHooks", package: "LottiePlayer"),
            .product(name: "MTProtoRustEngine", package: "TelegramEngine"),
            .product(name: "PeerMediaPaging", package: "PeerMediaUI"),
            .product(name: "PeerMediaUI", package: "PeerMediaUI"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SettingsUI", package: "SettingsUI"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramHelpers", package: "TelegramHelpers"),
            .product(name: "TelegramMedia", package: "TelegramMedia"),
            .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "WindowChrome", package: "LoomAppKit"),
        ] + linux),
        .executableTarget(name: "TelegramLinux", dependencies: ["TelegramStart", .product(name: "LinuxServices", package: "LinuxServices"), .product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "LottieRenderService", package: "TelegramXPC")]
                          + (pictureHelper ? [.product(name: "ImageDecodeService", package: "ImageDecodeXPC")] : []),
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath=$ORIGIN", "-Xlinker", "-rpath=" + hostLibrary], .when(platforms: [.linux]))]),
        .testTarget(name: "TelegramTests", dependencies: [
            "TelegramLinux", "TelegramStart",
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "IsolatedProcess", package: "PlatformIsolation"),
            .product(name: "LinuxServices", package: "LinuxServices"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LottiePlayer", package: "LottiePlayer"),
            .product(name: "LottieRemoteHooks", package: "LottiePlayer"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
        ]),
    ]
)
