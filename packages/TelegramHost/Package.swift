// swift-tools-version:5.9

import PackageDescription

let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let packages = ["ApiCredentials", "AuthUI", "InputDataUI", "LoomAppKit", "LoomTelegram", "LoomTelegramAPI", "LottiePlayer", "PlatformIsolation", "SettingsUI", "SharedCore", "TelegramContext", "TelegramCoreBackend", "TelegramHelpers", "TelegramTheme", "TelegramUtils", "TelegramXPC"]

let package = Package(
    name: "TelegramHost",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TelegramStart", targets: ["TelegramStart"]),
        .executable(name: "Telegram", targets: ["TelegramLinux"]),
    ],
    dependencies: [.package(name: "Loom", path: "../Loom"), .package(name: "LoomDesktop", path: "../Loom/Devkit/desktop"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramEngine", path: engine)]
        + packages.map { .package(name: $0, path: "../" + $0) },
    targets: [
        .target(name: "TelegramStart", dependencies: [
            .product(name: "ApiCredentials", package: "ApiCredentials"),
            .product(name: "AuthUI", package: "AuthUI"),
            .product(name: "EncryptionProvider", package: "TelegramEngine"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LottieRemoteHooks", package: "LottiePlayer"),
            .product(name: "MTProtoRustEngine", package: "TelegramEngine"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SettingsUI", package: "SettingsUI"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramHelpers", package: "TelegramHelpers"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "WindowChrome", package: "LoomAppKit"),
        ]),
        .executableTarget(name: "TelegramLinux", dependencies: ["TelegramStart", .product(name: "IsolatedProcess", package: "PlatformIsolation"), .product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "LottieRenderService", package: "TelegramXPC")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath=$ORIGIN", "-Xlinker", "-rpath=" + hostLibrary], .when(platforms: [.linux]))]),
        .testTarget(name: "TelegramTests", dependencies: [
            "TelegramLinux", "TelegramStart",
            .product(name: "IsolatedProcess", package: "PlatformIsolation"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LottiePlayer", package: "LottiePlayer"),
            .product(name: "LottieRemoteHooks", package: "LottiePlayer"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SharedCore", package: "SharedCore"),
        ]),
    ]
)
