// swift-tools-version:5.9
import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
if portableOnly && engine.isEmpty {
    FileHandle.standardError.write(Data("TELEGRAM_ENGINE is not set: run tools/engine/stage.py <folder> and set it to the absolute path of that folder\n".utf8))
    exit(1)
}
let mac: TargetDependencyCondition? = .when(platforms: [.macOS])
let coreLibraries: [String] = ["openssl/build/openssl/lib", "Mozjpeg/build", "libwebp/build/libwebp/lib"].map { "-L\(Context.packageDirectory)/../../core-xprojects/\($0)" }
let package = Package(
    name: "SharedCore",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SharedCore", type: .dynamic, targets: ["SharedCore", "TGUIKit", "LoomSignalBridge"]),
    ],
    dependencies: [
        .package(name: "BuildConfig", path: "../../submodules/BuildConfig"),
        .package(name: "Crc32", path: "../../submodules/telegram-ios/submodules/Crc32"),
        .package(name: "CryptoUtils", path: "../../submodules/telegram-ios/submodules/CryptoUtils"),
        .package(name: "DarwinDirStat", path: "../../submodules/telegram-ios/submodules/Utils/DarwinDirStat"),
        .package(name: "Emoji", path: "../../submodules/telegram-ios/submodules/Emoji"),
        .package(name: "EncryptionProvider", path: "../../submodules/telegram-ios/submodules/EncryptionProvider"),
        .package(name: "FlatBuffers", path: "../../submodules/telegram-ios/submodules/TelegramCore/FlatBuffers"),
        .package(name: "FlatSerialization", path: "../../submodules/telegram-ios/submodules/TelegramCore/FlatSerialization"),
        .package(name: "LeanRuntime", path: "../../submodules/telegram-ios/third-party/lean-runtime"),
        .package(name: "LeanSyncCore", path: "../../submodules/telegram-ios/submodules/TelegramCore/SyncCore"),
        .package(name: "LegacyReachability", path: "../../submodules/telegram-ios/submodules/Reachability/LegacyReachability"),
        .package(name: "ManagedFile", path: "../../submodules/telegram-ios/submodules/ManagedFile"),
        .package(name: "MediaPreuploadRegistry", path: "../../submodules/telegram-ios/submodules/MediaPreuploadRegistry"),
        .package(name: "NetworkPrimitives", path: "../../submodules/telegram-ios/submodules/MTProtoRustEngine/Primitives"),
        .package(name: "MurMurHash32", path: "../../submodules/telegram-ios/submodules/MurMurHash32"),
        .package(name: "NetworkLogging", path: "../../submodules/telegram-ios/submodules/NetworkLogging"),
        .package(name: "OpenSSLEncryption", path: "../../submodules/telegram-ios/submodules/OpenSSLEncryptionProvider"),
        .package(name: "PasscodeCore", path: "../../submodules/telegram-ios/submodules/PasscodeCore"),
        .package(name: "Postbox", path: "../../submodules/telegram-ios/submodules/Postbox"),
        .package(name: "RangeSet", path: "../../submodules/telegram-ios/submodules/Utils/RangeSet"),
        .package(name: "Reachability", path: "../../submodules/telegram-ios/submodules/Reachability"),
        .package(name: "sqlcipher", path: "../../submodules/telegram-ios/submodules/sqlcipher"),
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit"),
        .package(name: "StringTransliteration", path: "../../submodules/telegram-ios/submodules/StringTransliteration"),
        .package(name: "TelegramApi", path: "../../submodules/telegram-ios/submodules/TelegramApi"),
        .package(name: "TelegramCore", path: "../../submodules/telegram-ios/submodules/TelegramCore"),
        .package(name: "WebProxyTransport", path: "../../submodules/telegram-ios/submodules/WebProxyTransport"),
    ] + ["ColorPalette", "CurrencyFormat", "FoundationUtils", "ImageDecodeXPC", "InAppSettings", "Localization", "Loom", "NumberPluralization", "Strings", "Svg", "TelegramIconsTheme", "TelegramMediaResources", "ThemeSettings"].map { .package(name: $0, path: "../" + $0) },
    targets: [
        .target(name: "TGUIKit", dependencies: [.product(name: "LoomUIShared", package: "Loom")]),
        .target(name: "LoomSignalBridge", dependencies: [.product(name: "Colors", package: "Strings"), .product(name: "Strings", package: "Strings"), .product(name: "IdentifiedEquatable", package: "Strings"), .product(name: "LoomCoreShared", package: "Loom"), .product(name: "LoomUIShared", package: "Loom"), .product(name: "SwiftSignalKit", package: "SSignalKit")], exclude: ["Portable"]),
        .target(
            name: "SharedCoreExports",
            path: "Sources/SharedCoreExports",
            publicHeadersPath: "."
        ),
        .target(
            name: "SharedCore",
            dependencies: [
                .product(name: "FastBlur", package: "FoundationUtils"),
                .product(name: "LeanRuntime", package: "LeanRuntime", condition: mac),
                .product(name: "LeanSyncCoreC", package: "LeanSyncCore"),
                .product(name: "LegacyReachability", package: "LegacyReachability", condition: mac),
                .product(name: "ObjcUtils", package: "FoundationUtils", condition: mac),
                .product(name: "OpenSSLEncryption", package: "OpenSSLEncryption", condition: mac),
                .product(name: "SwiftSignalKit", package: "SSignalKit"),
                .product(name: "IdentifiedEquatable", package: "Strings"), .product(name: "Strings", package: "Strings"), .product(name: "Colors", package: "Strings"),
                .target(name: "SharedCoreExports", condition: mac),
            ] + ["BuildConfig", "ColorPalette", "Crc32", "CryptoUtils", "CurrencyFormat", "DarwinDirStat", "Emoji", "EncryptionProvider", "FlatBuffers", "FlatSerialization", "FoundationUtils", "ImageDecodeXPC", "InAppSettings", "Localization", "ManagedFile", "MediaPreuploadRegistry", "NetworkPrimitives", "MurMurHash32", "NetworkLogging", "NumberPluralization", "PasscodeCore", "Postbox", "RangeSet", "Reachability", "sqlcipher", "StringTransliteration", "Svg", "TelegramApi", "TelegramCore", "TelegramIconsTheme", "TelegramMediaResources", "ThemeSettings", "WebProxyTransport"].map { .product(name: $0, package: $0) },
            path: "Sources/SharedCore",
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-dead_strip"], .when(configuration: .release)),
                .unsafeFlags(coreLibraries),
                .linkedLibrary("ssl"),
                .linkedLibrary("crypto"),
                .linkedLibrary("jpeg"),
                .linkedLibrary("webp"),
                .linkedLibrary("webpdecoder"),
                .linkedLibrary("webpdemux"),
                .linkedLibrary("sharpyuv"),
                .linkedLibrary("bz2"),
                .linkedLibrary("iconv"),
                .linkedLibrary("z"),
                .linkedLibrary("c++"),
            ]
        ),
    ]
)

let engineModules = [
    "Crc32", "CryptoUtils", "DarwinDirStat", "Emoji", "EncryptionProvider", "FlatBuffers", "FlatSerialization", "LeanRuntime", "LeanSyncCoreC",
    "ManagedFile", "MediaPreuploadRegistry", "MurMurHash32", "NetworkLogging", "NetworkPrimitives", "PasscodeCore", "Postbox", "RangeSet", "Reachability",
    "sqlcipher", "StringTransliteration", "SwiftSignalKit", "TelegramApi", "TelegramCore", "WebProxyTransport",
]
let portableModules = [
    "ColorPalette", "CurrencyFormat", "FoundationUtils", "ImageDecodeXPC", "InAppSettings", "Localization", "NumberPluralization", "Strings", "Svg", "TelegramIconsTheme",
    "TelegramMediaResources", "ThemeSettings",
]
if portableOnly {
    #if os(macOS)
    let pixels: [Target.Dependency] = [.product(name: "MacPixels", package: "PlatformMac", condition: .when(platforms: [.macOS]))], pixelPackages: [Package.Dependency] = [.package(name: "PlatformMac", path: "../PlatformMac")]
    #else
    let pixels: [Target.Dependency] = [], pixelPackages: [Package.Dependency] = []
    #endif
    package.products = [.library(name: "SharedCore", targets: ["SharedCore", "TGUIKit"]), .library(name: "LoomSignalBridge", targets: ["LoomSignalBridge"])]
    package.dependencies = [.package(name: "TelegramEngine", path: engine), .package(name: "BuildConfig", path: "../../submodules/BuildConfig"), .package(name: "Loom", path: "../Loom"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")] + portableModules.map { .package(name: $0, path: "../" + $0) } + pixelPackages
    package.targets = [
        .target(name: "TGUIKit", dependencies: [.product(name: "LoomUI", package: "Loom", condition: mac)]),
        .target(
            name: "LoomSignalBridge",
            dependencies: ["LoomCore", "LoomNavigation", "LoomUI"].map { .product(name: $0, package: "Loom") } + ["Colors", "IdentifiedEquatable", "Strings"].map { .product(name: $0, package: "Strings") }
                + [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SwiftSignalKit", package: "TelegramEngine"), .product(name: "TelegramRust", package: "TelegramRust")] + pixels),
        .testTarget(name: "LoomSignalBridgeTests", dependencies: ["LoomSignalBridge"] + ["LoomCompiler", "LoomCore", "LoomNavigation", "LoomUI"].map { .product(name: $0, package: "Loom") } + [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "PlatformTestSupport", package: "PlatformServices", condition: .when(platforms: [.linux, .windows]))]),
        .target(
            name: "SharedCore",
            dependencies: engineModules.map { .product(name: $0, package: "TelegramEngine") } + portableModules.map { .product(name: $0, package: $0) }
                + [.product(name: "BuildConfig", package: "BuildConfig"), .product(name: "Colors", package: "Strings"), .product(name: "FastBlur", package: "FoundationUtils"), .product(name: "IdentifiedEquatable", package: "Strings")]),
    ]
}
