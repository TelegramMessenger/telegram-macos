// swift-tools-version:5.9

import PackageDescription

let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
let androidLibrary = Context.environment["LOOM_ANDROID_HOST"]
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let packages = ["ApiCredentials", "AppWiring", "AuthUI", "BoundedInflate", "CallsUI", "FeatureNavigation", "FoundationUtils", "HiddenChats", "InputDataUI", "InputTextView", "LocalAnimations", "LockdownMode", "LoomAppKit", "LoomCompilerXPC", "LoomTelegram", "LoomTelegramAPI", "LottiePlayer", "MediaDecodeXPC", "PeerInfoUI", "SceneEffects", "SettingsUI", "SharedCore", "TelegramCallsCore", "TelegramContext", "TelegramCoreBackend", "TelegramHelpers", "TelegramLinks", "TelegramMedia", "TelegramMediaImages", "TelegramTheme", "TelegramUtils"]

let shared = ["AvatarEditorUI", "ChatCore", "ChatListUI", "ChatModeTypes", "ChatUI", "EntertainmentUI", "FeatureScreensUI", "ModelPreviewUI", "WebAppUI"]

#if os(Linux)
let screens = shared + ["ChannelSettingsUI", "ImageCanvasUI", "InstantPageUI", "InviteLinksUI"]
let services: [Target.Dependency] = [.product(name: "PlatformLinux", package: "PlatformServices")]
let link = ["-rpath=$ORIGIN", "-rpath=" + hostLibrary]
let linuxStart: [Target.Dependency] = [.product(name: "LinuxServices", package: "LinuxServices")]
let securityKeys: [Target.Dependency] = [.product(name: "SecurityKeyFixtures", package: "PlatformServices")]
#elseif os(macOS)
let screens = shared + ["ChannelSettingsUI", "ImageCanvasUI", "InstantPageUI", "InviteLinksUI"]
let services: [Target.Dependency] = androidLibrary == nil ? [.product(name: "PlatformMac", package: "PlatformMac")] : []
let link = ["-rpath", "@executable_path/../Frameworks", "-rpath", hostLibrary]
let linuxStart: [Target.Dependency] = []
let securityKeys: [Target.Dependency] = []
#elseif os(Windows)
let screens = shared + ["ChannelSettingsUI", "ImageCanvasUI", "InviteLinksUI"]
let services: [Target.Dependency] = [.product(name: "PlatformWindows", package: "PlatformServices")]
let manifest = Context.packageDirectory + "/Windows/Telegram.exe.manifest"
let link = ["/STACK:8388608", "/SUBSYSTEM:WINDOWS", "/ENTRY:mainCRTStartup", "/MANIFEST:EMBED", "/MANIFESTUAC:NO", "/MANIFESTINPUT:" + manifest]
let linuxStart: [Target.Dependency] = []
let securityKeys: [Target.Dependency] = []
#else
let screens = shared
let services: [Target.Dependency] = []
let link: [String] = []
let linuxStart: [Target.Dependency] = []
let securityKeys: [Target.Dependency] = []
#endif

#if os(Windows)
let platformPackages: [Package.Dependency] = [.package(name: "WindowsServices", path: "../WindowsServices")]
let platform: [Target.Dependency] = services + [.product(name: "WindowsServices", package: "WindowsServices")]
let ownFilms: [String] = []
let linuxTests = ["CodeColoursTests.swift", "LottieHooksTests.swift", "PictureHelperTests.swift"]
#elseif os(macOS)
let platformPackages: [Package.Dependency] = androidLibrary == nil ? [.package(name: "PlatformMac", path: "../PlatformMac")] : []
let platform: [Target.Dependency] = services
let ownFilms = androidLibrary == nil ? ["StartFilms.swift"] : []
let linuxTests = ["AccountMediaTests.swift", "AccountPagesTests.swift", "CallsTests.swift", "CodeColoursTests.swift", "CommunityPageTests.swift", "DraftTests.swift", "FilmLayerTests.swift", "FirstChatsTests.swift", "GalleryWiringTests.swift", "LoomAppsTests.swift", "LottieHooksTests.swift", "PictureHelperTests.swift", "RunningCallTests.swift", "SendWindowSizeTests.swift", "SpeechTests.swift", "StartChatWindowsTests.swift"]
#else
let platformPackages: [Package.Dependency] = [.package(name: "LinuxServices", path: "../LinuxServices")]
let platform: [Target.Dependency] = services + [.product(name: "LinuxServices", package: "LinuxServices"), .product(name: "LinuxPortal", package: "LoomDesktop")]
let ownFilms: [String] = []
let linuxTests: [String] = []
#endif

#if os(macOS)
let helperPackages: [String] = []
let helperTests: [Target.Dependency] = []
#else
let helperPackages = ["AppAnalytics", "ChatCompactRows", "ChatHistoryModel", "ChatInputPanel", "GalleryUI", "LoomApps", "LoomPlugins", "MediaRecorder", "OnDeviceSpeech", "PlatformIsolation", "PreviewSenderUI", "TelegramXPC"]
let helperTests: [Target.Dependency] = [
    .product(name: "ApiCredentials", package: "ApiCredentials"),
    .product(name: "AppAnalytics", package: "AppAnalytics"),
    .product(name: "AvatarEditorUI", package: "AvatarEditorUI"),
    .product(name: "CallsUI", package: "CallsUI"),
    .product(name: "ChatHistoryModel", package: "ChatHistoryModel"),
    .product(name: "ChatInputPanel", package: "ChatInputPanel"),
    .product(name: "ChatCompactRows", package: "ChatCompactRows"),
    .product(name: "ChatListUI", package: "ChatListUI"),
    .product(name: "ChatModeTypes", package: "ChatModeTypes"),
    .product(name: "ChatUI", package: "ChatUI"),
    .product(name: "CodeHighlightXPC", package: "TelegramXPC"),
    .product(name: "FeatureNavigation", package: "FeatureNavigation"),
    .product(name: "GalleryUI", package: "GalleryUI"),
    .product(name: "IsolatedProcess", package: "PlatformIsolation"), .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
    .product(name: "LockdownMode", package: "LockdownMode"),
    .product(name: "LoomAppsBridge", package: "LoomApps"),
    .product(name: "LoomAppsCore", package: "LoomApps"),
    .product(name: "LoomAssetHelperServer", package: "LoomCompilerXPC"),
    .product(name: "LoomCompilerServer", package: "LoomCompilerXPC"),
    .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
    .product(name: "LoomDesktopHost", package: "LoomDesktop"),
    .product(name: "LoomPlugins", package: "LoomPlugins"),
    .product(name: "LoomTelegram", package: "LoomTelegram"),
    .product(name: "MediaRecorder", package: "MediaRecorder"),
    .product(name: "ModelPreviewGLTF", package: "ModelPreviewUI"),
    .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"),
    .product(name: "PreviewSenderUI", package: "PreviewSenderUI"),
    .product(name: "SettingsUI", package: "SettingsUI"),
    .product(name: "TelegramApi", package: "TelegramEngine"),
    .product(name: "TelegramCallsCore", package: "TelegramCallsCore"),
]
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
            .product(name: "ApiCredentials", package: "ApiCredentials"),
            .product(name: "AppUpdates", package: "FoundationUtils"),
            .product(name: "AppWiring", package: "AppWiring"),
            .product(name: "AuthUI", package: "AuthUI"),
            .product(name: "CallsUI", package: "CallsUI"),
            .product(name: "ClientNative", package: "TelegramEngine"),
            .product(name: "ContentDigest", package: "BoundedInflate"),
            .product(name: "EncryptionProvider", package: "TelegramEngine"),
            .product(name: "FeatureNavigation", package: "FeatureNavigation"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "InputTextView", package: "InputTextView"),
            .product(name: "LockdownDialogs", package: "LockdownMode"),
            .product(name: "LoomAssetHelper", package: "LoomCompilerXPC"),
            .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "LocalAnimations", package: "LocalAnimations"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LottiePlayer", package: "LottiePlayer"),
            .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"),
            .product(name: "MTProtoRustEngine", package: "TelegramEngine"),
            .product(name: "NotificationsCore", package: "FeatureScreensUI"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SceneEffects", package: "SceneEffects"),
            .product(name: "SettingsUI", package: "SettingsUI"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramCallsCore", package: "TelegramCallsCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramHelpers", package: "TelegramHelpers"),
            .product(name: "TelegramMedia", package: "TelegramMedia"),
            .product(name: "TelegramMediaImages", package: "TelegramMediaImages"),
            .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "WindowChrome", package: "LoomAppKit"),
        ] + screens.map { .product(name: $0, package: $0) } + services + linuxStart, exclude: ownFilms),
        .executableTarget(name: "TelegramDesktop", dependencies: ["TelegramStart", .product(name: "CLoomHost", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "PlatformServices", package: "PlatformServices")] + platform,
                          linkerSettings: [.unsafeFlags(linkerFlags, .when(platforms: [.linux, .macOS, .windows]))]),
        .testTarget(name: "DeviceNameTests", dependencies: [
            "TelegramStart",
            .product(name: "ApiCredentials", package: "ApiCredentials"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramHelpers", package: "TelegramHelpers"),
        ]),
        .testTarget(name: "TelegramTests", dependencies: [
            "TelegramStart", .product(name: "AccountTestSupport", package: "TelegramContext"),
            .product(name: "AppUpdates", package: "FoundationUtils"),
            .product(name: "AppWiring", package: "AppWiring"),
            .product(name: "ChatCore", package: "ChatCore"),
            .product(name: "FeatureScreensUI", package: "FeatureScreensUI"),
            .product(name: "HiddenChats", package: "HiddenChats"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "InputTextView", package: "InputTextView"),
            .product(name: "LocalAnimations", package: "LocalAnimations"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LottiePlayer", package: "LottiePlayer"),
            .product(name: "PeerInfoUI", package: "PeerInfoUI"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "SceneEffects", package: "SceneEffects"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramHelpers", package: "TelegramHelpers"),
            .product(name: "TelegramLinks", package: "TelegramLinks"),
            .product(name: "TelegramMedia", package: "TelegramMedia"),
            .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "ThemeTestSupport", package: "TelegramTheme"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
        ] + platform + securityKeys + helperTests, exclude: linuxTests, linkerSettings: [.unsafeFlags(linkerFlags, .when(platforms: [.linux])), .unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
    ]
)

if androidLibrary != nil {
    package.products = [.library(name: "Telegram", type: .dynamic, targets: ["TelegramAndroid"])]
    package.targets = package.targets.filter { $0.name == "TelegramStart" } + [
        .target(name: "CAndroidProcess"),
        .target(name: "TelegramAndroid", dependencies: ["CAndroidProcess", "TelegramStart", .product(name: "CLoomHost", package: "Loom"), .product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "PlatformServices", package: "PlatformServices")]),
    ]
}
