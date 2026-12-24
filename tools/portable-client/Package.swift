// swift-tools-version:6.0

import Foundation
import PackageDescription

let callsLibrary = Context.environment["CLIENT_CALLS_LIBRARY"]

let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? "host/gpui/target/release"

func linked(_ name: String, _ others: [LinkerSetting] = [], in library: String, or built: String) -> [LinkerSetting] {
    let folder = Context.environment[library] ?? built + "/target/release"
#if os(Windows)
    return [.unsafeFlags(["-L" + folder])] + [name, "ws2_32", "userenv", "ntdll", "bcrypt", "advapi32"].map { .linkedLibrary($0) }
#else
    return [.unsafeFlags([folder + "/lib\(name).a"])] + others
#endif
}

#if os(Windows)
let hostLink: [String] = ["/STACK:8388608", "/MANIFEST:EMBED", "/MANIFESTUAC:NO", "/MANIFESTINPUT:" + Context.packageDirectory + "/app/ClientApp.exe.manifest"]
#elseif os(macOS)
let hostLink = ["-rpath", "@executable_path", "-rpath", hostLibrary]
#else
let hostLink = ["--disable-new-dtags", "-rpath=$ORIGIN", "-rpath=$ORIGIN/lib"] + (Context.environment["CLIENT_PACKAGE"] == nil ? ["-rpath=" + hostLibrary] : [])
#endif

let tests = portable + [.unsafeFlags(["-Xfrontend", "-disable-cross-import-overlays"], .when(platforms: [.macOS]))]

let linux = Target.Dependency.target(name: "PlatformLinux", condition: .when(platforms: [.linux]))
let windows = Target.Dependency.target(name: "PlatformWindows", condition: .when(platforms: [.windows]))

#if os(macOS)
let currencyStrings: [Target.Dependency] = []
#else
let currencyStrings: [Target.Dependency] = ["Localization"]
#endif

func service(_ name: String, _ dependencies: [Target.Dependency] = []) -> Target {
    return .target(name: name, dependencies: dependencies, path: "Sources/\(name)", swiftSettings: [.swiftLanguageMode(.v5)])
}

func shared(_ name: String, _ dependencies: [Target.Dependency] = [], exclude: [String] = [], resources: [Resource] = [], screens: Bool = false) -> Target {
    return .target(name: name, dependencies: dependencies, path: "Sources/\(name)", exclude: exclude + (screens ? ["Loom"] : []), resources: resources, swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-suppress-warnings"])],
                   plugins: screens || exclude.contains("Icons") ? [.plugin(name: "LoomScreensPlugin")] : [])
}

let clientSettings: [SwiftSetting] = portable + [.define("LOOM_CAPTURE"), .define("LOOM_PLATFORM_SERVICES", .when(platforms: [.linux, .windows])), .define("LOOM_SIGNAL_BRIDGE", .when(platforms: [.linux, .windows]))]
let package = Package(
    name: "PortableClient",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PortableClient", targets: ["Postbox", "SwiftSignalKit", "TelegramCore", "TelegramApi", "MTProtoRustEngine", "NetworkPrimitives"]),
    ],
    dependencies: [.package(name: "Loom", path: "loom")],
    targets: targets + [
        .target(name: "CLoomHost", path: "Sources/CLoomHost", publicHeadersPath: "include"),
        .target(name: "ClientPlatform", path: "Sources/ClientPlatform", publicHeadersPath: "include", linkerSettings: ["crypt32", "shell32", "advapi32", "user32"].map { .linkedLibrary($0, .when(platforms: [.windows])) }),
        module("ClientSession", ["ClientPlatform", "PlatformServices", "TelegramCore", "Postbox", "SwiftSignalKit", "MTProtoRustEngine", "EncryptionProvider"]),
        module("ClientTestSupport", ["TelegramCore", "Postbox", "SwiftSignalKit"]),
        .testTarget(name: "ClientSessionTests", dependencies: ["ClientSession", "ClientTestSupport", "NetworkPrimitives", "PlatformServices", "TelegramCore", "Postbox", "SwiftSignalKit", "PortableFoundation"], path: "Sources/ClientSessionTests", swiftSettings: tests),
        .executableTarget(name: "ClientProbe", dependencies: ["ClientSession", "TelegramCore", "Postbox", "SwiftSignalKit", "PortableFoundation"], path: "Sources/ClientProbe", swiftSettings: portable),
        module("LoomTelegramAPI", ["LoomCore"]),
        service("PlatformServices"),
        module("ContentDigest"),
        service("PlatformLinux", ["ContentDigest", "PlatformServices"]),
        .target(name: "CWinHTTP", path: "Sources/CWinHTTP", linkerSettings: [.linkedLibrary("winhttp", .when(platforms: [.windows]))]),
        .target(name: "PlatformWindowsAudioNative", path: "Sources/PlatformWindowsAudioNative", linkerSettings: [.linkedLibrary("winmm", .when(platforms: [.windows]))]),
        service("PlatformWindows", ["CWinHTTP", "PlatformServices", "PlatformWindowsAudioNative"]),
        service("HostInput", ["CLoomHost", "PlatformServices"]),
        module("ColorLiterals"),
        module("IdentifiedEquatable"),
        module("Strings", ["ColorLiterals", "IdentifiedEquatable", "PlatformServices"]),
        module("Colors", ["LoomCore", "PlatformServices", "Strings"]),
        .target(name: "ColorPalette", dependencies: ["Colors", "PlatformServices", "Strings"], path: "Sources/ColorPalette", resources: [.copy("Palettes")], swiftSettings: portable),
        module("FoundationUtils", ["SwiftSignalKit"]),
        module("TextDetection", ["LoomCore"]),
        module("InAppSettings", ["PlatformServices", "Postbox", "Strings", "SwiftSignalKit", "TelegramCore"]),
        module("ThemeSettings", ["ColorPalette", "Colors", "InAppSettings", "Postbox", "Strings", "SwiftSignalKit", "TelegramCore"]),
        module("TelegramMediaResources", ["Colors", "PlatformServices", "Postbox", "Strings", "SwiftSignalKit", "TelegramCore"]),
        module("CallDeviceRouting"),
        module("TelegramEngineBackend", ["CallDeviceRouting", "Colors", "FoundationUtils", "InAppSettings", "LoomCore", "LoomTelegramAPI", "NetworkPrimitives", "PlatformServices", "Postbox", "Strings", "SwiftSignalKit", "TelegramCore", "TelegramMediaResources", "TextDetection", "ThemeSettings"]),
        module("TelegramLinks", ["NetworkPrimitives", "Postbox", "Strings", "TelegramCore"]),
        .target(name: "CurrencyFormat", dependencies: currencyStrings + ["PortableFoundation"], path: "Sources/CurrencyFormat", exclude: currencyStrings.isEmpty ? ["GramsText.swift", "Strings+CurrencyFormat.swift"] : [], resources: [.copy("Resources/currencies.json")], swiftSettings: portable),
        module("SettingsState"),
        module("SettingsRules", ["LoomCore", "LoomTelegramAPI", "NetworkPrimitives", "Postbox", "SettingsState", "SwiftSignalKit", "TelegramCore"]),
        .target(name: "IsolatedProcessNative", path: "Sources/IsolatedProcessNative"),
        service("IsolatedProcess", ["IsolatedProcessNative", "PlatformServices"]),
        service("ImageDecodeIsolated", ["PlatformServices"]),
        service("ImageDecodeHelperCore", ["ImageDecodeIsolated", "PlatformServices"]),
        .target(name: "CLoomMedia", path: "Sources/CLoomMedia", publicHeadersPath: "include", linkerSettings: linked("loom_media", in: "CLIENT_MEDIA_LIBRARY", or: "host/media")),
        .executableTarget(
            name: "ImageDecodeHelper",
            dependencies: ["CLoomMedia", "ImageDecodeHelperCore", "ImageDecodeIsolated", "IsolatedProcess", "PlatformServices"],
            path: "Sources/ImageDecodeHelper",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(name: "MediaPlaybackNative", path: "Sources/MediaPlaybackNative", publicHeadersPath: "include", linkerSettings: linked("media_playback", [.linkedLibrary("stdc++", .when(platforms: [.linux])), .linkedLibrary("c++", .when(platforms: [.macOS]))], in: "CLIENT_PLAYBACK_LIBRARY", or: "playback")),
        service("MediaPlayback", ["PlatformServices"]),
        .executableTarget(
            name: "MediaPlaybackHelper",
            dependencies: ["MediaPlaybackNative", "MediaPlayback", "IsolatedProcess", "PlatformServices"],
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
            swiftSettings: clientSettings,
            linkerSettings: [
                .unsafeFlags(["-L", hostLibrary] + hostLink.flatMap { ["-Xlinker", $0] }), .linkedLibrary("loom_gpui"),
                .unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"], .when(platforms: [.windows], configuration: .release)),
            ]
        ),
        .testTarget(
            name: "ClientAppTests",
            dependencies: ["ChatPollRules", "ClientApp", "ClientTestSupport", "ClientPlatform", "ColorPalette", "Colors", "ContentDigest", "EmojiCatalog", "ImageDecodeIsolated", "InAppSettings", "IsolatedProcess", "LoomCompiler", "LoomCore", "MediaPlayback", "NetworkPrimitives", "PlatformServices", "Postbox", "SettingsRules", "SharedMediaRows", "SwiftSignalKit", "TelegramApi", "TelegramCore", "TelegramEngineBackend", "PortableFoundation", linux, windows],
            path: "Sources/ClientAppTests",
            swiftSettings: tests
        ),
    ],
    cxxLanguageStandard: .cxx20
)

#if os(Linux) || os(Windows)
let core: [Target.Dependency] = ["SharedCore", "LoomSignalBridge", "LoomCore", "LoomUI"]
package.targets += [
    shared("NumberPluralization"), shared("Localization", ["TelegramCore", "NumberPluralization", "Strings"]), shared("FastBlur"),
    shared("ImageDecodeValidation"), shared("BoundedMemory"), shared("ImageDecodeTransport", ["ImageDecodeValidation", "BoundedMemory", "PlatformServices"]),
    shared("ImageDecodeXPC", ["Colors", "PlatformServices", "ImageDecodeTransport", "BoundedMemory", "LoomCore"]), shared("SvgPlayback"), shared("Svg", ["SvgPlayback"]), shared("TelegramIconsTheme"), shared("ApiCredentials"),
    shared("BuildConfig", ["ContentDigest"]), shared("SharedCore", ["BuildConfig", "ColorPalette", "Crc32", "CryptoUtils", "CurrencyFormat", "DarwinDirStat", "Emoji", "EncryptionProvider", "FlatBuffers", "FlatSerialization", "FastBlur", "FoundationUtils", "ImageDecodeXPC", "InAppSettings", "LeanSyncCoreC",
                          "Localization", "ManagedFile", "MediaPreuploadRegistry", "NetworkPrimitives", "MurMurHash32", "NetworkLogging", "NumberPluralization", "Postbox", "RangeSet", "Reachability", "sqlcipher", "SwiftSignalKit",
                          "IdentifiedEquatable", "Strings", "Colors", "StringTransliteration", "Svg", "TelegramApi", "TelegramCore", "TelegramIconsTheme", "TelegramMediaResources", "ThemeSettings", "WebProxyTransport"]),
    shared("LoomSignalBridge", ["Colors", "IdentifiedEquatable", "LoomCore", "LoomCoreAnimation", "LoomNavigation", "LoomUI", "PlatformServices", "Strings", "SwiftSignalKit"]), shared("TelegramContext", core), shared("AppAnalytics", core),
    shared("ThemeInk", ["LoomCore", "LoomUI"], screens: true), shared("TelegramTheme", core + ["LoomNavigation", "ThemeInk", "ApiCredentials"], exclude: ["ResourcesQueue.swift", "Icons"]),
    shared("LocalizedDateFormatting", core), shared("RepliesPeerIds", core), shared("TelegramUtils", core + ["LocalizedDateFormatting", "RepliesPeerIds", "TelegramTheme", "TelegramContext"]),
    shared("LoomTelegram", ["Colors", "LoomCore", "PlatformServices"], resources: ["prelude.loom", "families", "contracts.json", "TelegramLibraries.json", "modules"].map { .copy("Resources/\($0)") }),
    .executableTarget(name: "loom-screens", dependencies: ["LoomTelegram", "LoomCompiler", "LoomCore"], path: "Sources/loom-screens", swiftSettings: [.swiftLanguageMode(.v5)]),
    .plugin(name: "LoomScreensPlugin", capability: .buildTool(), dependencies: ["loom-screens"]),
    shared("InputDataUI", core + ["TelegramContext", "TelegramTheme", "TelegramUtils", "AppAnalytics", "LoomTelegram", "LoomNavigation"], screens: true),
]
package.targets.first { $0.name == "ClientApp" }?.dependencies += ["InputDataUI", "LoomSignalBridge"]
#endif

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
        module("HLSPlayback"), module("BroadcastPlayback", ["HLSPlayback"]),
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

let loomProducts = Set(engine + portableViews)

for target in package.targets {
    target.dependencies = target.dependencies.map { dependency in
        guard case let .byNameItem(name, condition) = dependency, loomProducts.contains(name) else { return dependency }
        return .product(name: name, package: "Loom", condition: condition)
    }
}
package.targets.first { $0.name == "ClientApp" }?.dependencies += engine.dropFirst(2).map { .product(name: $0, package: "Loom") }
    + portableViews.map { .product(name: $0, package: "Loom", condition: .when(platforms: [.linux, .windows])) }
