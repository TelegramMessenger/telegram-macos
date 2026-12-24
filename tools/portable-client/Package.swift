// swift-tools-version:6.0

import Foundation
import PackageDescription

let engineModules: Set<String> = []

let servicesPackage = ""

let services: Target.Dependency = engineModules.isEmpty ? "PlatformServices" : .product(name: "PlatformServices", package: "PlatformServices")

let nativeLibrary = Context.environment["CLIENT_NATIVE_LIBRARY"] ?? Context.packageDirectory + "/native/target/release"

let callsLibrary = Context.environment["CLIENT_CALLS_LIBRARY"]

let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? "host/gpui/target/release"

let mediaLibrary = Context.environment["CLIENT_MEDIA_LIBRARY"] ?? "host/media/target/release"

#if os(Windows)
let mediaLink: [LinkerSetting] = [.unsafeFlags(["-L\(mediaLibrary)"]), .linkedLibrary("loom_media")] + ["ws2_32", "userenv", "ntdll", "bcrypt", "advapi32"].map { .linkedLibrary($0) }
#else
let mediaLink: [LinkerSetting] = [.unsafeFlags([mediaLibrary + "/libloom_media.a"])]
#endif

let playbackLibrary = Context.environment["CLIENT_PLAYBACK_LIBRARY"] ?? "playback/target/release"

#if os(Windows)
let playbackLink: [LinkerSetting] = [.unsafeFlags(["-L\(playbackLibrary)"]), .linkedLibrary("client_playback")] + ["ws2_32", "userenv", "ntdll", "bcrypt", "advapi32"].map { .linkedLibrary($0) }
#elseif os(macOS)
let playbackLink: [LinkerSetting] = [.unsafeFlags([playbackLibrary + "/libclient_playback.a"]), .linkedLibrary("c++")]
#else
let playbackLink: [LinkerSetting] = [.unsafeFlags([playbackLibrary + "/libclient_playback.a"]), .linkedLibrary("stdc++")]
#endif

#if os(Windows)
let hostLink: [String] = ["/STACK:8388608", "/MANIFEST:EMBED", "/MANIFESTUAC:NO", "/MANIFESTINPUT:" + Context.packageDirectory + "/app/ClientApp.exe.manifest"]
#elseif os(macOS)
let hostLink = ["-rpath", "@executable_path", "-rpath", hostLibrary]
#else
let hostLink = ["--disable-new-dtags", "-rpath=$ORIGIN", "-rpath=$ORIGIN/lib"] + (Context.environment["CLIENT_PACKAGE"] == nil ? ["-rpath=" + hostLibrary] : [])
#endif

let portable: [SwiftSetting] = [
    .swiftLanguageMode(.v5),
    .unsafeFlags(["-Xfrontend", "-import-module", "-Xfrontend", "PortableFoundation", "-suppress-warnings"]),
    .unsafeFlags(["-Xfrontend", "-sil-verify-none"], .when(platforms: [.windows], configuration: .release)),
]
let tests = portable + [.unsafeFlags(["-Xfrontend", "-disable-cross-import-overlays"], .when(platforms: [.macOS]))]

let api: [SwiftSetting] = [
    .define("TELEGRAM_NEWS_FEED_API"),
    .define("TELEGRAM_BOT_PROFILE_WIDGET_API"),
    .define("TELEGRAM_AGENT_API"),
    .define("TELEGRAM_PAGE_BLOCK_GROUP_API"),
]

let commonCrypto = Target.Dependency.target(name: "CommonCrypto", condition: .when(platforms: [.windows, .linux]))

let linux = Target.Dependency.target(name: "PlatformLinux", condition: .when(platforms: [.linux]))
let windows = Target.Dependency.target(name: "PlatformWindows", condition: .when(platforms: [.windows]))

func module(_ name: String, _ dependencies: [Target.Dependency] = [], resources: [Resource] = [], settings: [SwiftSetting] = []) -> Target {
    return .target(name: name, dependencies: dependencies + ["PortableFoundation"], path: "Sources/\(name)", resources: resources, swiftSettings: portable + settings)
}

func service(_ name: String, _ dependencies: [Target.Dependency] = []) -> Target {
    return .target(name: name, dependencies: dependencies, path: "Sources/\(name)", swiftSettings: [.swiftLanguageMode(.v5)])
}

let package = Package(
    name: "PortableClient",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PortableClient", targets: ["Postbox", "SwiftSignalKit", "TelegramCore", "TelegramApi", "MTProtoRustEngine", "NetworkPrimitives"]),
    ],
    dependencies: [.package(name: "Loom", path: "loom")],
    targets: [
        .target(name: "CLoomHost", path: "Sources/CLoomHost", publicHeadersPath: "include"),
        .target(name: "PortablePOSIX", path: "Sources/PortablePOSIX", publicHeadersPath: "include"),
        .target(name: "ClientPlatform", path: "Sources/ClientPlatform", publicHeadersPath: "include", linkerSettings: [
            .linkedLibrary("crypt32", .when(platforms: [.windows])),
            .linkedLibrary("shell32", .when(platforms: [.windows])),
            .linkedLibrary("advapi32", .when(platforms: [.windows])),
            .linkedLibrary("user32", .when(platforms: [.windows])),
        ]),
        .target(name: "ClientNative", path: "Sources/ClientNative", publicHeadersPath: "include", linkerSettings: [
            .unsafeFlags(["-L\(nativeLibrary)"]),
            .linkedLibrary("client_native"),
            .linkedLibrary("asound", .when(platforms: [.linux])),
            .linkedLibrary("ole32", .when(platforms: [.windows])),
            .linkedLibrary("propsys", .when(platforms: [.windows])),
            .linkedFramework("AudioToolbox", .when(platforms: [.macOS])),
            .linkedFramework("CoreAudio", .when(platforms: [.macOS])),
            .linkedFramework("Security", .when(platforms: [.macOS])),
            .linkedLibrary("ws2_32", .when(platforms: [.windows])),
            .linkedLibrary("userenv", .when(platforms: [.windows])),
            .linkedLibrary("ntdll", .when(platforms: [.windows])),
            .linkedLibrary("bcrypt", .when(platforms: [.windows])),
            .linkedLibrary("advapi32", .when(platforms: [.windows])),
        ]),
        .target(name: "CommonCrypto", dependencies: ["ClientNative"], path: "Sources/CommonCrypto", publicHeadersPath: "include"),
        .target(name: "MTProtoEngineFFI", dependencies: ["ClientNative"], path: "Sources/MTProtoEngineFFI", publicHeadersPath: "include"),
        .target(name: "MurMurHashC", path: "Sources/MurMurHashC", publicHeadersPath: "include"),
        .target(
            name: "sqlcipher",
            dependencies: [commonCrypto],
            path: "Sources/sqlcipher",
            publicHeadersPath: "PublicHeaders",
            cSettings: [
                .headerSearchPath("PublicHeaders"),
                .define("SQLITE_HAS_CODEC", to: "1"),
                .define("SQLCIPHER_CRYPTO_CC", to: "1"),
                .define("SQLITE_EXTRA_INIT", to: "sqlcipher_extra_init"),
                .define("SQLITE_EXTRA_SHUTDOWN", to: "sqlcipher_extra_shutdown"),
                .define("SQLITE_THREADSAFE", to: "1"),
                .define("SQLITE_TEMP_STORE", to: "2"),
                .define("SQLITE_ENABLE_FTS5", to: "1"),
                .define("HAVE_USLEEP", to: "1", .when(platforms: [.linux, .macOS])),
                .define("SQLITE_DEFAULT_MEMSTATUS", to: "0"),
                .define("SQLITE_OMIT_LOAD_EXTENSION", to: "1"),
                .define("SQLITE_OMIT_DECLTYPE", to: "1"),
                .define("SQLITE_OMIT_PROGRESS_CALLBACK", to: "1"),
                .define("SQLITE_OMIT_DEPRECATED", to: "1"),
                .define("NDEBUG", to: "1"),
                .define("SQLITE_MAX_MMAP_SIZE", to: "0"),
                .unsafeFlags(["-O2", "-w"]),
            ]
        ),
        .target(
            name: "LeanMimalloc",
            path: "Sources/LeanMimalloc",
            sources: ["lean_static.cpp"],
            publicHeadersPath: "public",
            cxxSettings: [
                .headerSearchPath("include"),
                .define("MI_SECURE", to: "0"),
                .define("MI_WIN_NOREDIRECT"),
                .define("_CRT_SECURE_NO_WARNINGS"),
                .define("_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH", .when(platforms: [.windows])),
                .unsafeFlags(["-O3", "-DNDEBUG", "-w"]),
            ],
            linkerSettings: [
                .linkedLibrary("psapi", .when(platforms: [.windows])),
                .linkedLibrary("shell32", .when(platforms: [.windows])),
                .linkedLibrary("user32", .when(platforms: [.windows])),
            ]
        ),
        .target(
            name: "LeanRuntime",
            dependencies: ["LeanMimalloc"],
            path: "Sources/LeanRuntime",
            exclude: ["runtime/CMakeLists.txt", "runtime/uv", "runtime/libuv.cpp", "runtime/process.cpp", "runtime/openssl.cpp"],
            sources: ["runtime"],
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("."),
                .headerSearchPath("../LeanMimalloc/src"),
                .headerSearchPath("../LeanMimalloc/include"),
                .define("LEAN_WIN_STACK_SIZE", to: "1048576", .when(platforms: [.windows])),
                .define("LEAN_MULTI_THREAD"),
                .define("__CLANG__"),
                .define("MI_SECURE", to: "0"),
                .define("LEAN_WINDOWS", .when(platforms: [.windows])),
                .define("NOMINMAX", .when(platforms: [.windows])),
                .define("WIN32_LEAN_AND_MEAN", .when(platforms: [.windows])),
                .define("_CRT_SECURE_NO_WARNINGS", .when(platforms: [.windows])),
                .define("_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH", .when(platforms: [.windows])),
                .unsafeFlags(["-O3", "-DNDEBUG", "-ffp-contract=off", "-w"]),
            ]
        ),
        .target(name: "LeanHost", dependencies: ["LeanRuntime"], path: "Sources/LeanHost", publicHeadersPath: "include"),
        .target(
            name: "LeanSyncCoreC",
            dependencies: ["LeanHost"],
            path: "Sources/LeanSyncCoreC",
            sources: ["src"],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include"),
                .unsafeFlags(["-O1", "-DNDEBUG", "-ffp-contract=off", "-w"]),
            ]
        ),
        .target(name: "PortableFoundation", dependencies: ["PortablePOSIX"], path: "Sources/PortableFoundation", swiftSettings: [.swiftLanguageMode(.v5)]),
        module("SwiftSignalKit"),
        module("CryptoUtils", ["ClientNative"]),
        module("EncryptionProvider"),
        module("Crc32", ["ClientNative"]),
        module("StringTransliteration"),
        module("NetworkLogging", ["NetworkPrimitives"]),
        module("DarwinDirStat"),
        module("Reachability", ["SwiftSignalKit"]),
        module("MurMurHash32", ["MurMurHashC"]),
        module("WebProxyTransport", ["ClientNative", commonCrypto]),
        module("NetworkPrimitives", ["ClientNative", commonCrypto, "CryptoUtils", "EncryptionProvider", services]),
        module("ManagedFile", ["SwiftSignalKit"]),
        module("RangeSet"),
        module("Emoji"),
        module("MediaPreuploadRegistry", ["SwiftSignalKit"]),
        module("SimBindRules"),
        module("RichTextEditorCore"),
        module("FlatBuffers"),
        module("FlatSerialization", ["FlatBuffers"]),
        module("Postbox", ["MurMurHash32", "SwiftSignalKit", "ManagedFile", "RangeSet", "sqlcipher", "StringTransliteration", "DarwinDirStat", "CryptoUtils", "Crc32", "LeanSyncCoreC"]),
        module("TelegramApi"),
        module("TelegramCore", [
            "Postbox", "SwiftSignalKit", "NetworkPrimitives", "WebProxyTransport", "TelegramApi", "CryptoUtils", "NetworkLogging", "DarwinDirStat",
            "Reachability", "Emoji", "FlatBuffers", "FlatSerialization", "EncryptionProvider", "MediaPreuploadRegistry", "SimBindRules", "LeanSyncCoreC",
        ], settings: api),
        module("MTProtoRustEngineMapping"),
        module("MTProtoRustEngine", ["ClientNative", "TelegramCore", "SwiftSignalKit", "NetworkPrimitives", "MTProtoEngineFFI", "MTProtoRustEngineMapping"]),
        module("ClientSession", ["ClientPlatform", "PlatformServices", "TelegramCore", "Postbox", "SwiftSignalKit", "MTProtoRustEngine", "EncryptionProvider"]),
        module("ClientTestSupport", ["TelegramCore", "Postbox", "SwiftSignalKit"]),
        .testTarget(name: "ClientSessionTests", dependencies: ["ClientSession", "ClientTestSupport", "NetworkPrimitives", "PlatformServices", "TelegramCore", "Postbox", "SwiftSignalKit", "PortableFoundation"], path: "Sources/ClientSessionTests", swiftSettings: tests),
        .executableTarget(name: "ClientProbe", dependencies: ["ClientSession", "TelegramCore", "Postbox", "SwiftSignalKit", "PortableFoundation"], path: "Sources/ClientProbe", swiftSettings: portable),
        module("LoomTelegramAPI", ["LoomCore"]),
        service("PlatformServices"),
        service("PlatformLinux", ["PlatformServices"]),
        service("PlatformWindows", ["PlatformServices"]),
        service("HostInput", ["CLoomHost", "PlatformServices"]),
        module("ColorLiterals"),
        module("IdentifiedEquatable"),
        module("Strings", ["ColorLiterals", "IdentifiedEquatable", "PlatformServices"]),
        module("Colors", ["LoomCore", "PlatformServices", "Strings"]),
        .target(name: "ColorPalette", dependencies: ["Colors", "PlatformServices", "Strings"], path: "Sources/ColorPalette", resources: [.copy("Palettes")], swiftSettings: portable),
        module("FoundationUtils", ["PlatformServices", "SwiftSignalKit"]),
        module("TextDetection", ["LoomCore"]),
        module("InAppSettings", ["PlatformServices", "Postbox", "Strings", "SwiftSignalKit", "TelegramCore"]),
        module("ThemeSettings", ["ColorPalette", "Colors", "InAppSettings", "Postbox", "Strings", "SwiftSignalKit", "TelegramCore"]),
        module("TelegramMediaResources", ["Colors", "PlatformServices", "Postbox", "Strings", "SwiftSignalKit", "TelegramCore"]),
        module("CallDeviceRouting"),
        module("TelegramEngineBackend", ["CallDeviceRouting", "Colors", "FoundationUtils", "InAppSettings", "LoomCore", "LoomTelegramAPI", "NetworkPrimitives", "PlatformServices", "Postbox", "Strings", "SwiftSignalKit", "TelegramCore", "TelegramMediaResources", "TextDetection", "ThemeSettings"]),
        module("TelegramLinks", ["NetworkPrimitives", "Postbox", "Strings", "TelegramCore"]),
        .target(name: "CurrencyFormat", dependencies: ["PlatformServices", "PortableFoundation"], path: "Sources/CurrencyFormat", exclude: ["GramsText.swift", "Strings+CurrencyFormat.swift"], resources: [.copy("Resources/currencies.json")], swiftSettings: portable),
        module("SettingsState"),
        module("SettingsRules", ["LoomCore", "LoomTelegramAPI", "NetworkPrimitives", "Postbox", "SettingsState", "SwiftSignalKit", "TelegramCore"]),
        .target(name: "IsolatedProcessNative", path: "Sources/IsolatedProcessNative"),
        service("IsolatedProcess", ["IsolatedProcessNative", "PlatformServices"]),
        service("ImageDecodeIsolated", ["PlatformServices"]),
        service("ImageDecodeHelperCore", ["ImageDecodeIsolated", "PlatformServices"]),
        .target(name: "CLoomMedia", path: "Sources/CLoomMedia", publicHeadersPath: "include", linkerSettings: mediaLink),
        .executableTarget(
            name: "ImageDecodeHelper",
            dependencies: ["CLoomMedia", "ImageDecodeHelperCore", "ImageDecodeIsolated", "IsolatedProcess", "PlatformServices"],
            path: "Sources/ImageDecodeHelper",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(name: "CLoomPlayback", path: "Sources/CLoomPlayback", publicHeadersPath: "include", linkerSettings: playbackLink),
        service("MediaPlayback", ["PlatformServices"]),
        .executableTarget(
            name: "MediaPlaybackHelper",
            dependencies: ["CLoomPlayback", "MediaPlayback", "IsolatedProcess", "PlatformServices"],
            path: "Sources/MediaPlaybackHelper",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        module("AlbumGeometry"),
        module("ChatPollRules", ["FoundationUtils", "Postbox", "TelegramCore"]),
        module("PollDraftRules"),
        module("EmojiCatalog", ["LoomCore", "Postbox", "TelegramCore"]),
        module("SharedMediaRows", ["LoomCore", "Postbox", "TelegramCore"]),
        module("ClientDownloads", ["PlatformServices", "Postbox", "SwiftSignalKit"]),
        .testTarget(name: "ClientDownloadsTests", dependencies: ["ClientDownloads", "PlatformServices", "Postbox", "SwiftSignalKit"], path: "Sources/ClientDownloadsTests", swiftSettings: tests),
        module("ClientUploads", ["AlbumGeometry", "ImageDecodeIsolated", "MediaPlayback", "PlatformServices", "Postbox", "SwiftSignalKit", "TelegramCore"]),
        .testTarget(name: "ClientUploadsTests", dependencies: ["ClientUploads", "ImageDecodeIsolated", "MediaPlayback", "PlatformServices", "Postbox", "SwiftSignalKit", "TelegramCore"], path: "Sources/ClientUploadsTests", swiftSettings: tests),
        .executableTarget(
            name: "ClientApp",
            dependencies: [
                "AlbumGeometry", "ChatPollRules", "ClientDownloads", "ClientSession", "ClientUploads", "ClientNative", "ClientPlatform", "CLoomHost", "EmojiCatalog", "HostInput", "LoomTelegramAPI", "TelegramCore", "Postbox", "SwiftSignalKit", "PortableFoundation",
                "LoomCore", "LoomCompiler", "ImageDecodeIsolated", "MediaPlayback", "IsolatedProcess", "PlatformServices", "PollDraftRules", "SettingsRules", "SharedMediaRows", "TelegramLinks", "TextDetection", "CurrencyFormat", "ColorPalette", "Colors", "CallDeviceRouting", "FoundationUtils", "InAppSettings", "TelegramEngineBackend", "ThemeSettings", linux, windows,
            ],
            path: "Sources/ClientApp",
            exclude: ["Calls/OngoingCallContext.swift", "Calls/Group"],
            swiftSettings: portable + [.define("LOOM_CAPTURE"), .define("LOOM_PLATFORM_SERVICES", .when(platforms: [.linux, .windows]))],
            linkerSettings: [
                .unsafeFlags(["-L", hostLibrary] + hostLink.flatMap { ["-Xlinker", $0] }), .linkedLibrary("loom_gpui"),
                .unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"], .when(platforms: [.windows], configuration: .release)),
            ]
        ),
        .testTarget(
            name: "ClientAppTests",
            dependencies: ["ChatPollRules", "ClientApp", "ClientTestSupport", "ClientPlatform", "ColorPalette", "Colors", "EmojiCatalog", "ImageDecodeIsolated", "InAppSettings", "IsolatedProcess", "LoomCompiler", "LoomCore", "MediaPlayback", "NetworkPrimitives", "PlatformServices", "Postbox", "SettingsRules", "SharedMediaRows", "SwiftSignalKit", "TelegramApi", "TelegramCore", "TelegramEngineBackend", "PortableFoundation", linux, windows],
            path: "Sources/ClientAppTests",
            swiftSettings: tests
        ),
    ],
    cxxLanguageStandard: .cxx20
)

#if os(macOS)
package.targets.append(service("PlatformColorMac", ["PlatformServices"]))
package.targets.first { $0.name == "Colors" }?.dependencies.append("PlatformColorMac")
#endif

if let callsLibrary {
    package.targets += [
        .target(name: "CCallEngine", path: "Sources/CCallEngine", publicHeadersPath: "include", linkerSettings: [
            .unsafeFlags(["-L\(callsLibrary)"]), .linkedLibrary("call_engine"),
        ] + (Context.environment["CLIENT_PACKAGE"] == nil ? [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", callsLibrary], .when(platforms: [.linux, .macOS]))] : [])),
        service("CallParts", ["PlatformServices"]),
        module("CallEngine", ["CCallEngine", "CallParts", "PlatformServices"]),
        module("HLSPlayback"), module("BroadcastPlayback", ["HLSPlayback"]), module("ContentDigest"),
        .testTarget(name: "CallEngineTests", dependencies: ["CallEngine", "PortableFoundation"], path: "Sources/CallEngineTests", swiftSettings: portable),
    ]
    for target in package.targets where ["ClientApp", "ClientAppTests"].contains(target.name) {
        target.dependencies += ["BroadcastPlayback", "CallEngine", "CallParts", "ContentDigest", "HLSPlayback"]
        target.exclude = []
        target.swiftSettings?.append(.define("CLIENT_CALLS"))
    }
    #if os(Linux)
    package.targets += [
        .target(name: "CCallParts", path: "Sources/CCallParts", publicHeadersPath: "include", linkerSettings: [.unsafeFlags(["-L\(callsLibrary)"]), .linkedLibrary("call_parts")]),
        service("CallPartsServer", ["CallParts", "CCallParts", "IsolatedProcess", "PlatformServices"]),
        .executableTarget(name: "CallPartsService", dependencies: ["CallPartsServer"], path: "Sources/CallPartsService", swiftSettings: [.swiftLanguageMode(.v5)], linkerSettings: [
            .unsafeFlags(["-Xlinker", "-rpath=$ORIGIN"] + (Context.environment["CLIENT_PACKAGE"] == nil ? ["-Xlinker", "-rpath=\(callsLibrary)"] : [])),
        ]),
    ]
    #endif
}

#if os(Linux)
package.targets.append(service("LinuxPortal", ["CLoomHost", "HostInput", "PlatformLinux", "PlatformServices"]))
for target in package.targets where ["ClientApp", "ClientAppTests"].contains(target.name) {
    target.dependencies.append("LinuxPortal")
}
#endif

let engine = ["LoomCore", "LoomCompiler", "LoomGeometry", "LoomCoreAnimation", "LoomLayoutPlans", "LoomNavigation"]
let portableViews = ["LoomUI", "LoomAudio", "LoomSpelling", "Loom2D", "Loom3D"]

for target in package.targets {
    target.dependencies = target.dependencies.map { dependency in
        guard case let .byNameItem(name, condition) = dependency, engine.contains(name) else { return dependency }
        return .product(name: name, package: "Loom", condition: condition)
    }
}
package.targets.first { $0.name == "ClientApp" }?.dependencies += engine.dropFirst(2).map { .product(name: $0, package: "Loom") }
    + portableViews.map { .product(name: $0, package: "Loom", condition: .when(platforms: [.linux, .windows])) }

if !engineModules.isEmpty {
    package.dependencies = [.package(path: servicesPackage)]
    package.products = engineModules.sorted().map { .library(name: $0, targets: [$0]) }
    package.targets.removeAll { !engineModules.contains($0.name) }
}
