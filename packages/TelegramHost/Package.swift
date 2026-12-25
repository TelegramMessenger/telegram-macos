// swift-tools-version:5.9

import PackageDescription

let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let packages = ["ApiCredentials", "AppWiring", "AuthUI", "InputDataUI", "LoomAppKit", "LoomTelegram", "LoomTelegramAPI", "SettingsUI", "SharedCore", "TelegramContext", "TelegramCoreBackend", "TelegramHelpers", "TelegramMedia", "TelegramTheme", "TelegramUtils"]

let screens = ["AvatarEditorUI"]

#if os(Linux)
let services: [Target.Dependency] = [.product(name: "PlatformLinux", package: "PlatformServices")]
let link = ["-rpath=$ORIGIN", "-rpath=" + hostLibrary]
#elseif os(Windows)
let services: [Target.Dependency] = [.product(name: "PlatformWindows", package: "PlatformServices")]
let manifest = Context.packageDirectory + "/../Loom/Devkit/desktop/windows/LoomDesktop.exe.manifest"
let link = ["/STACK:8388608", "/SUBSYSTEM:WINDOWS", "/ENTRY:mainCRTStartup", "/MANIFEST:EMBED", "/MANIFESTUAC:NO", "/MANIFESTINPUT:" + manifest]
#else
let services: [Target.Dependency] = []
let link: [String] = []
#endif

#if os(Windows)
let platformPackages: [Package.Dependency] = []
let platform: [Target.Dependency] = services
#else
let platformPackages: [Package.Dependency] = [.package(name: "LinuxServices", path: "../LinuxServices")]
let platform: [Target.Dependency] = [.product(name: "LinuxServices", package: "LinuxServices")]
#endif

let package = Package(
    name: "TelegramHost",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TelegramStart", targets: ["TelegramStart"]),
        .executable(name: "Telegram", targets: ["TelegramDesktop"]),
    ],
    dependencies: [.package(name: "Loom", path: "../Loom"), .package(name: "LoomDesktop", path: "../Loom/Devkit/desktop"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramEngine", path: engine)]
        + screens.map { .package(name: $0, path: "../" + $0) }
        + packages.map { .package(name: $0, path: "../" + $0) } + platformPackages,
    targets: [
        .target(name: "TelegramStart", dependencies: [
            .product(name: "ApiCredentials", package: "ApiCredentials"),
            .product(name: "AppWiring", package: "AppWiring"),
            .product(name: "AuthUI", package: "AuthUI"),
            .product(name: "AvatarEditorUI", package: "AvatarEditorUI"),
            .product(name: "ClientNative", package: "TelegramEngine"),
            .product(name: "EncryptionProvider", package: "TelegramEngine"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "MTProtoRustEngine", package: "TelegramEngine"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SettingsUI", package: "SettingsUI"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramHelpers", package: "TelegramHelpers"),
            .product(name: "TelegramMedia", package: "TelegramMedia"),
            .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "WindowChrome", package: "LoomAppKit"),
        ] + services),
        .executableTarget(name: "TelegramDesktop", dependencies: ["TelegramStart", .product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "PlatformServices", package: "PlatformServices")] + platform,
                          linkerSettings: [.unsafeFlags(link.flatMap { ["-Xlinker", $0] }, .when(platforms: [.linux, .windows]))]),
        .testTarget(name: "TelegramTests", dependencies: ["TelegramStart", .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "SharedCore", package: "SharedCore"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramUtils", package: "TelegramUtils")]),
    ]
)
