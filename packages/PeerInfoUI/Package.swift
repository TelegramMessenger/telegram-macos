// swift-tools-version:5.9
import PackageDescription
#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let macOnlyTests = ["PeerInfoAvatarUploadWindowTests.swift", "PeerInfoHostedLayerTests.swift", "PeerMediaLoomRulesWindowTests.swift"]
let full = !portableOnly || Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HTMLBubbles", "../HTMLBubbles"),
    ("HostedRows", "../HostedRows"),
    ("TelegramTheme", "../TelegramTheme"),
    ("UniqueGiftBackground", "../UniqueGiftBackground"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("TelegramHelpers", "../TelegramHelpers"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramLinks", "../TelegramLinks"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("LocalAnimations", "../LocalAnimations"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("HiddenChats", "../HiddenChats"),
    ("InputTextView", "../InputTextView"),
    ("LockdownMode", "../LockdownMode"),
    ("ChatCore", "../ChatCore"),
    ("ChatInputPanel", "../ChatInputPanel"),
    ("ChatMessageContent", "../ChatMessageContent"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("AppAnalytics", "../AppAnalytics"),
    ("TelegramRust", "../TelegramRust"),
]

let engineDependencies: [Package.Dependency] = [
    .package(name: "LoomAppKit", path: "../LoomAppKit"),
    .package(name: "ChatHeaderPanels", path: "../ChatHeaderPanels"), .package(name: "InputView", path: "../InputView"), .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
] + deps.map { .package(name: $0.0, path: $0.1) }
let macDependencies: [Package.Dependency] = [.package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC")]
let shared: [Target.Dependency] = deps.map { .product(name: $0.0, package: $0.0) }
let bridge: [Target.Dependency] = portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : []
let macTests: [Target.Dependency] = portableOnly ? [] : [.product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "ImageDecodeServer", package: "ImageDecodeXPC")]
let rules: [Target] = [
    .target(name: "PeerInfoLayout"), .testTarget(name: "PeerInfoLayoutTests", dependencies: ["PeerInfoLayout"]),
    .target(name: "PeerInfoRules", dependencies: [.product(name: "LoomCore", package: "Loom")]),
    .testTarget(name: "PeerInfoRulesTests", dependencies: ["PeerInfoRules", "LoomTelegram", .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom")],
                linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
    .target(name: "PeerInfoHeaderActions", dependencies: [.product(name: "LoomApp", package: "Loom")]),
    .testTarget(name: "PeerInfoHeaderActionsTests", dependencies: ["PeerInfoHeaderActions", .product(name: "LoomCore", package: "Loom")]),
]
let screens: [Target] = [
    .target(
        name: "PeerInfoUI",
        dependencies: [
            .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            "PeerInfoLayout", "PeerInfoRules", "PeerInfoHeaderActions", .product(name: "CaptureExclusion", package: "ChatHeaderPanels"), .product(name: "LockdownDialogs", package: "LockdownMode"),
            .product(name: "ChatPermissions", package: "ChatModeTypes"),
            .product(name: "ProfileMusicAnalysis", package: "TelegramMedia"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
        ] + bridge + shared,
        path: "Sources/PeerInfoUI",
        exclude: ["Loom"],
        swiftSettings: [.unsafeFlags(["-module-alias", "CoreGraphics=LoomGeometry"], .when(platforms: [.linux, .windows, .android]))],
        plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    .testTarget(
        name: "PeerInfoUITests",
        dependencies: [
            .product(name: "WindowChrome", package: "LoomAppKit"),
            "PeerInfoUI",
            "PeerInfoRules",
            "PeerInfoHeaderActions", .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "PlatformTestSupport", package: "PlatformServices"),
            .product(name: "FeatureNavigation", package: "FeatureNavigation"),
            .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
            .product(name: "HostedRows", package: "HostedRows"),
            .product(name: "InputDataUI", package: "InputDataUI"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LockdownMode", package: "LockdownMode"),
            .product(name: "TelegramMedia", package: "TelegramMedia"),
            .product(name: "SharedCore", package: "SharedCore"),
            .product(name: "TelegramContext", package: "TelegramContext"),
            .product(name: "TelegramTheme", package: "TelegramTheme"),
            .product(name: "InputView", package: "InputView"),
            .product(name: "ThemeTestSupport", package: "TelegramTheme"), .product(name: "UITestSupport", package: "TelegramUtils"),
        ] + bridge + macTests,
        path: "Tests/PeerInfoUITests",
        exclude: portableOnly ? macOnlyTests : [], linkerSettings: portableOnly ? [] : [.unsafeFlags(["-L", Context.packageDirectory + "/../../core-xprojects/libopus/build/libopus/lib"]), .linkedLibrary("opus")]),
]

let package = Package(
    name: "PeerInfoUI",
    platforms: [.macOS(.v10_13)],
    products: full ? [.library(name: "PeerInfoUI", targets: ["PeerInfoUI"])] : [],
    dependencies: [.package(name: "Loom", path: "../Loom"), .package(name: "LoomTelegram", path: "../LoomTelegram")] + (full ? engineDependencies : []) + (portableOnly ? [] : macDependencies),
    targets: rules + (full ? screens : [])
)
