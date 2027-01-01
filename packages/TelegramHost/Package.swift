// swift-tools-version:5.9

import PackageDescription

let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
let androidLibrary = Context.environment["LOOM_ANDROID_HOST"]
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let packages = ["ApiCredentials", "AppWiring", "AuthUI", "BoundedInflate", "CallsUI", "ChatCore", "ChatHistoryModel", "FeatureNavigation", "FoundationUtils", "HiddenChats", "InputDataUI", "InputTextView", "LocalAnimations", "LoomAppKit", "LoomCompilerXPC", "LoomTelegram", "LoomTelegramAPI", "LottiePlayer", "MediaDecodeXPC", "MediaRecorder", "PeerInfoUI", "SceneEffects", "SettingsUI", "SharedCore", "TelegramCallsCore", "TelegramContext", "TelegramCoreBackend", "TelegramHelpers", "TelegramLinks", "TelegramMedia", "TelegramMediaImages", "TelegramTheme", "TelegramUtils"]

let shared = ["AvatarEditorUI", "ChatListUI", "ChatUI", "FeatureScreensUI", "ModelPreviewUI", "WebAppUI"]

#if os(Linux)
let screens = shared + ["ChannelSettingsUI", "ImageCanvasUI", "InstantPageUI", "InviteLinksUI"]
let services: [Target.Dependency] = [.product(name: "PlatformLinux", package: "PlatformServices")]
let link = ["-rpath=$ORIGIN", "-rpath=" + hostLibrary]
let ownStart: [Target.Dependency] = [.product(name: "AudioDecodeXPC", package: "TelegramXPC"), .product(name: "LinuxServices", package: "LinuxServices")]
let securityKeys: [Target.Dependency] = [.product(name: "SecurityKeyFixtures", package: "PlatformServices")]
#elseif os(macOS)
let screens = shared + ["ChannelSettingsUI", "ImageCanvasUI", "InstantPageUI", "InviteLinksUI"]
let services: [Target.Dependency] = androidLibrary == nil ? [.product(name: "PlatformMac", package: "PlatformMac")] : []
let link = ["-rpath", "@executable_path/../Frameworks", "-rpath", hostLibrary]
let ownStart: [Target.Dependency] = []
let securityKeys: [Target.Dependency] = []
#elseif os(Windows)
let screens = shared + ["ChannelSettingsUI", "ImageCanvasUI", "InviteLinksUI"]
let services: [Target.Dependency] = [.product(name: "PlatformWindows", package: "PlatformServices")]
let manifest = Context.packageDirectory + "/Windows/Telegram.exe.manifest"
let link = ["/STACK:8388608", "/SUBSYSTEM:WINDOWS", "/ENTRY:mainCRTStartup", "/MANIFEST:EMBED", "/MANIFESTUAC:NO", "/MANIFESTINPUT:" + manifest]
let ownStart: [Target.Dependency] = [.product(name: "AudioDecodeXPC", package: "TelegramXPC")]
let securityKeys: [Target.Dependency] = []
#else
let screens = shared
let services: [Target.Dependency] = []
let link: [String] = []
let ownStart: [Target.Dependency] = []
let securityKeys: [Target.Dependency] = []
#endif

#if os(Windows)
let platformPackages: [Package.Dependency] = [.package(name: "WindowsServices", path: "../WindowsServices")]
let platform: [Target.Dependency] = services + [.product(name: "WindowsServices", package: "WindowsServices")]
let ownFilms: [String] = []
let linuxTests = ["CodeColoursTests.swift", "FormulaTextTests.swift", "LottieHooksTests.swift", "PictureHelperTests.swift"]
#elseif os(macOS)
let platformPackages: [Package.Dependency] = androidLibrary == nil ? [.package(name: "PlatformMac", path: "../PlatformMac")] : []
let platform: [Target.Dependency] = services
let ownFilms = androidLibrary == nil ? ["StartFilms.swift"] : []
let linuxTests = ["AccountMediaTests.swift", "CallsTests.swift", "CodeColoursTests.swift", "DraftTests.swift", "FilmLayerTests.swift", "FirstChatsTests.swift", "FormulaTextTests.swift", "GalleryWiringTests.swift", "LoomAppsTests.swift", "LottieHooksTests.swift", "PictureHelperTests.swift", "RunningCallTests.swift", "SendWindowSizeTests.swift", "SpeechTests.swift", "StartArrivalsTests.swift", "StartChatWindowsTests.swift"]
#else
let platformPackages: [Package.Dependency] = [.package(name: "LinuxServices", path: "../LinuxServices")]
let platform: [Target.Dependency] = services + [.product(name: "LinuxServices", package: "LinuxServices"), .product(name: "LinuxPortal", package: "LoomDesktop")]
let ownFilms: [String] = []
let linuxTests: [String] = []
#endif

#if os(macOS)
let helperPackages = ["ChatInputPanel", "ChatModeTypes", "LockdownMode"]
let helperTests: [Target.Dependency] = ["ApiCredentials", "ChatHistoryModel", "ChatInputPanel", "ChatListUI", "ChatModeTypes", "FeatureNavigation", "LockdownMode"].map { .product(name: $0, package: $0) }
#else
let helperPackages = ["AppAnalytics", "ChatInputPanel", "ChatModeTypes", "GalleryUI", "InstantPageRendering", "LockdownMode", "LoomApps", "LoomPlugins", "OnDeviceSpeech", "PlatformIsolation", "PreviewSenderUI", "TelegramXPC"]
let helperTests: [Target.Dependency] = [
    .product(name: "CodeHighlightXPC", package: "TelegramXPC"),
    .product(name: "IsolatedProcess", package: "PlatformIsolation"), .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
    .product(name: "LoomAppsBridge", package: "LoomApps"),
    .product(name: "LoomAppsCore", package: "LoomApps"),
    .product(name: "LoomAssetHelperServer", package: "LoomCompilerXPC"),
    .product(name: "LoomCompilerServer", package: "LoomCompilerXPC"),
    .product(name: "ModelPreviewServer", package: "ModelPreviewUI"),
    .product(name: "TelegramApi", package: "TelegramEngine"),
] + ["ApiCredentials", "AppAnalytics", "AvatarEditorUI", "CallsUI", "ChatHistoryModel", "ChatInputPanel", "ChatListUI", "ChatModeTypes", "FeatureNavigation", "GalleryUI", "InstantPageRendering", "LockdownMode", "LoomCompilerXPC", "LoomPlugins", "LoomTelegram", "MediaRecorder", "OnDeviceSpeech", "PreviewSenderUI", "SettingsUI", "TelegramCallsCore"].map { .product(name: $0, package: $0) }
#endif

let dependencies: [Package.Dependency] = [.package(name: "Loom", path: "../Loom"), .package(name: "LoomDesktop", path: "../Loom/Devkit/desktop"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramEngine", path: engine)]
let features: [Package.Dependency] = (screens + packages + helperPackages).map { .package(name: $0, path: "../" + $0) }
let linkerFlags: [String] = link.flatMap { ["-Xlinker", $0] }

let package = Package(
    name: "TelegramHost",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Telegram", targets: ["TelegramDesktop"]),
    ],
    dependencies: dependencies + features + platformPackages,
    targets: [
        .target(name: "TelegramStart", dependencies: [
            .product(name: "AppUpdates", package: "FoundationUtils"),
            .product(name: "ClientNative", package: "TelegramEngine"),
            .product(name: "ContentDigest", package: "BoundedInflate"),
            .product(name: "EncryptionProvider", package: "TelegramEngine"),
            .product(name: "LoomAssetHelper", package: "LoomCompilerXPC"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomRenderer", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "MTProtoRustEngine", package: "TelegramEngine"),
            .product(name: "NotificationsCore", package: "FeatureScreensUI"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
            .product(name: "WindowChrome", package: "LoomAppKit"),
        ] + ["ApiCredentials", "AppWiring", "AuthUI", "CallsUI", "ChatHistoryModel", "FeatureNavigation", "InputDataUI", "InputTextView", "LoomCompilerXPC", "LoomTelegram", "LoomTelegramAPI", "LocalAnimations", "LottiePlayer", "MediaDecodeXPC", "MediaRecorder", "PlatformServices", "SceneEffects", "SettingsUI", "SharedCore", "TelegramCallsCore", "TelegramContext", "TelegramHelpers", "TelegramMedia", "TelegramMediaImages", "TelegramTheme", "TelegramUtils"].map { .product(name: $0, package: $0) } + screens.map { .product(name: $0, package: $0) } + services + ownStart, exclude: ownFilms),
        .executableTarget(name: "TelegramDesktop", dependencies: ["TelegramStart", .product(name: "CLoomHost", package: "Loom"), .product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "PlatformServices", package: "PlatformServices")] + platform,
                          linkerSettings: [.unsafeFlags(linkerFlags, .when(platforms: [.linux, .macOS, .windows]))]),
        .testTarget(name: "DeviceNameTests", dependencies: [
            "TelegramStart", .product(name: "LoomDesktopHost", package: "LoomDesktop"),
        ] + ["ApiCredentials", "PlatformServices", "SharedCore", "TelegramContext", "TelegramHelpers"].map { .product(name: $0, package: $0) }, linkerSettings: [.unsafeFlags(linkerFlags, .when(platforms: [.linux, .macOS]))]),
        .testTarget(name: "TelegramTests", dependencies: [
            "TelegramStart", .product(name: "AccountTestSupport", package: "TelegramContext"),
            .product(name: "AppUpdates", package: "FoundationUtils"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomDesktopHost", package: "LoomDesktop"),
            .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
            .product(name: "ThemeTestSupport", package: "TelegramTheme"),
        ] + ["AppWiring", "ChatCore", "ChatUI", "FeatureScreensUI", "HiddenChats", "InputDataUI", "InputTextView", "LocalAnimations", "LoomTelegramAPI", "LottiePlayer", "PeerInfoUI", "PlatformServices", "SceneEffects", "SharedCore", "TelegramContext", "TelegramHelpers", "TelegramLinks", "TelegramMedia", "TelegramTheme", "TelegramUtils"].map { .product(name: $0, package: $0) } + platform + securityKeys + helperTests, exclude: linuxTests, linkerSettings: [.unsafeFlags(linkerFlags, .when(platforms: [.linux, .macOS])), .unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
    ]
)

if androidLibrary != nil {
    let mediaNative = Context.environment["TELEGRAM_ANDROID_MEDIA_NATIVE"] ?? Context.packageDirectory + "/.build/android/media-native/lib"
    for name in ["PlatformIsolation", "ImageDecodeXPC", "TelegramXPC"] where !(screens + packages + helperPackages).contains(name) {
        package.dependencies.append(.package(name: name, path: "../" + name))
    }
    package.products = [.library(name: "Telegram", type: .dynamic, targets: ["TelegramAndroid"])]
    package.targets = package.targets.filter { $0.name == "TelegramStart" } + [
        .target(name: "CAndroidProcess"),
        .target(name: "TelegramAndroid", dependencies: ["CAndroidProcess", "TelegramStart", .product(name: "IsolatedProcess", package: "PlatformIsolation"), .product(name: "CLoomHost", package: "Loom"), .product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "PlatformServices", package: "PlatformServices")], linkerSettings: [.unsafeFlags(["-L" + mediaNative, "-Xlinker", "--version-script=\(Context.packageDirectory)/Android/exports.map", "-Xlinker", "--no-undefined"]), .linkedLibrary("MediaContext")]),
    ]
}
