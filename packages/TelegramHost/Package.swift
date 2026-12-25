// swift-tools-version:5.9

import Foundation
import PackageDescription

let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let packages = ["ApiCredentials", "AuthUI", "InputDataUI", "LinuxServices", "LoomAppKit", "LoomTelegram", "LoomTelegramAPI", "SettingsUI", "SharedCore", "TelegramContext", "TelegramCoreBackend", "TelegramHelpers", "TelegramTheme", "TelegramUtils"]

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
    dependencies: [.package(name: "Loom", path: "../Loom"), .package(name: "LoomDesktop", path: "../Loom/Devkit/desktop"), .package(name: "PlatformIsolation", path: "../PlatformIsolation"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramEngine", path: engine)]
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
            .product(name: "LoomUI", package: "Loom"),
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
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "WindowChrome", package: "LoomAppKit"),
        ] + linux),
        .executableTarget(name: "TelegramLinux", dependencies: ["TelegramStart", .product(name: "LinuxServices", package: "LinuxServices"), .product(name: "LoomDesktopHost", package: "LoomDesktop")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath=$ORIGIN", "-Xlinker", "-rpath=" + hostLibrary], .when(platforms: [.linux]))]),
        .testTarget(name: "TelegramTests", dependencies: [
            "TelegramLinux", "TelegramStart",
            .product(name: "ApiCredentials", package: "ApiCredentials"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "IsolatedProcess", package: "PlatformIsolation"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramHelpers", package: "TelegramHelpers"),
            .product(name: "TelegramMedia", package: "TelegramMedia"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
        ]),
    ]
)

#if os(Linux)
let native = Context.packageDirectory + "/../../core-xprojects/"
for (owner, helpers, libraries) in [
    ("DocumentXPC", ["DocumentService", "DocumentFastService"], [""]),
    ("ImageDecodeXPC", ["ImageDecodeService"], ["loom-media/build/libloom_media.a"]),
    ("MediaDecodeXPC", ["MediaDecodeService"], ["arm64", "x64"].map { "ffmpeg/build/\($0)/include/libavformat/avformat.h" }),
] where libraries.contains(where: { FileManager.default.fileExists(atPath: native + $0) }) {
    package.dependencies.append(.package(name: owner, path: "../" + owner))
    package.targets.first { $0.name == "TelegramLinux" }?.dependencies += helpers.map { .product(name: $0, package: owner) }
}
#endif
