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
    ("InputTextView", "../InputTextView"),
    ("LockdownMode", "../LockdownMode"),
    ("ChatCore", "../ChatCore"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("AppAnalytics", "../AppAnalytics"),
]

var packageDependencies: [Package.Dependency] = [.package(name: "Loom", path: "../Loom"), .package(name: "LoomTelegram", path: "../LoomTelegram")]
if full {
    packageDependencies += [
        .package(name: "InputView", path: "../InputView"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ]
    packageDependencies += deps.map { .package(name: $0.0, path: $0.1) }
}
if !portableOnly {
    packageDependencies += [.package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC")]
}
var targets: [Target] = [
    .target(name: "PeerInfoLayout"), .testTarget(name: "PeerInfoLayoutTests", dependencies: ["PeerInfoLayout"]),
    .target(name: "PeerInfoRules", dependencies: [.product(name: "LoomCore", package: "Loom")]),
    .testTarget(name: "PeerInfoRulesTests", dependencies: ["PeerInfoRules", "LoomTelegram", .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom")],
                linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
    .target(name: "PeerInfoHeaderActions", dependencies: [.product(name: "LoomCore", package: "Loom")]),
    .testTarget(name: "PeerInfoHeaderActionsTests", dependencies: ["PeerInfoHeaderActions", .product(name: "LoomCore", package: "Loom")]),
]
if full {
    var uiDependencies: [Target.Dependency] = [
        .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
        "PeerInfoLayout", "PeerInfoRules", "PeerInfoHeaderActions", .product(name: "LockdownDialogs", package: "LockdownMode"),
        .product(name: "ChatPermissions", package: "ChatModeTypes"),
        .product(name: "ProfileMusicAnalysis", package: "TelegramMedia"),
        .product(name: "LoomCore", package: "Loom"), .product(name: "LoomTelegram", package: "LoomTelegram"),
        .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
    ]
    uiDependencies += portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : []
    uiDependencies += deps.map { .product(name: $0.0, package: $0.0, condition: nil) }
    var testDependencies: [Target.Dependency] = [
        "PeerInfoUI", "PeerInfoLayout", "PeerInfoRules", "PeerInfoHeaderActions",
        .product(name: "FeatureNavigation", package: "FeatureNavigation"), .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
        .product(name: "HostedRows", package: "HostedRows"), .product(name: "InputDataUI", package: "InputDataUI"),
        .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
        .product(name: "LockdownMode", package: "LockdownMode"), .product(name: "TelegramMedia", package: "TelegramMedia"),
        .product(name: "SharedCore", package: "SharedCore"), .product(name: "TelegramContext", package: "TelegramContext"),
        .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "TelegramUtils", package: "TelegramUtils"), .product(name: "InputView", package: "InputView"),
    ]
    testDependencies += portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : [.product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "ImageDecodeServer", package: "ImageDecodeXPC")]
    targets += [
        .target(
            name: "PeerInfoUI",
            dependencies: uiDependencies,
            path: "Sources/PeerInfoUI",
            exclude: ["Loom"],
            swiftSettings: [.unsafeFlags(["-module-alias", "CoreGraphics=LoomGeometry"], .when(platforms: [.linux, .windows]))],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "PeerInfoUITests", dependencies: testDependencies, path: "Tests/PeerInfoUITests", exclude: portableOnly ? macOnlyTests : []),
    ]
}

let package = Package(
    name: "PeerInfoUI",
    platforms: [.macOS(.v10_13)],
    products: full ? [.library(name: "PeerInfoUI", targets: ["PeerInfoUI"])] : [],
    dependencies: packageDependencies,
    targets: targets
)
