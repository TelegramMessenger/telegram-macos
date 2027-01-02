// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""

let pollDraftTargets: [Target] = [
    .target(name: "PollDraftRules"),
    .testTarget(name: "PollDraftRulesTests", dependencies: ["PollDraftRules"]),
]

let crashSignalMarker: [Target] = [
    .target(name: "CrashSignalMarker"),
    .executableTarget(name: "CrashSignalMarkerChild", dependencies: ["CrashSignalMarkerCrashes"], path: "Tests/CrashSignalMarkerChild"),
    .target(name: "CrashSignalMarkerCrashes", dependencies: ["CrashSignalMarker"], path: "Tests/CrashSignalMarkerCrashes"),
    .testTarget(name: "CrashSignalMarkerTests", dependencies: ["CrashSignalMarkerChild"]),
]
let macCrashSignalMarker: [Target] = [
    .target(name: "CrashSignalMarker"),
    .target(name: "CrashSignalMarkerTestSupport", dependencies: ["CrashSignalMarker"], path: "Tests/CrashSignalMarkerTestSupport"),
]

let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
let drawsPictures = portableOnly && ["libloom_gpui.so", "libloom_gpui.dylib", "loom_gpui.lib"].contains { FileManager.default.fileExists(atPath: hostLibrary + "/" + $0) }
let package: Package
if !portableOnly || !engine.isEmpty {
let deps = [
    "AppAnalytics", "ChatCore", "ChatHistoryModel", "ChatInputPanel", "ChatMessageContent", "ChatModeTypes", "FeatureNavigation", "HiddenChats", "TelegramMedia", 
    "InlineStickerLayer", "InputDataUI", "InputView", "InstantPageRendering", "LocalAnimations", "LoomTelegram", "LoomTelegramAPI", "MediaRecorder", "SharedCore", "TelegramContext",
    "TelegramMediaImages", "TelegramRust", "TelegramTheme", "TelegramUtils", "OnDeviceSpeech", "PlatformServices",
]
let notificationDeps = ["ApiCredentials", "ChatModeTypes", "HiddenChats", "SharedCore", "TelegramContext", "TelegramTheme", "TelegramUtils"]
let testDeps = [
    "AppAnalytics", "ChatCore", "ChatModeTypes", "FeatureNavigation", "HiddenChats", "InputDataUI", "InputView", "LocalAnimations", "LoomTelegram", "LoomTelegramAPI", "MediaRecorder", "PlatformServices",
    "SharedCore", "TelegramContext", "TelegramMedia", "TelegramTheme",
]
let macPackages = portableOnly ? [] : ["LoomAppKit", "PlatformMac"]
let macTests: [Target.Dependency] = portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : ["CrashSignalMarkerTestSupport"]
let markerChild: [Target.Dependency] = portableOnly ? ["CrashSignalMarkerChild"] : []
let editor: Package.Dependency = portableOnly
    ? .package(name: "TelegramEngine", path: engine)
    : .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor")
let named: [Package.Dependency] = (["ApiCredentials"] + deps + macPackages).map { .package(name: $0, path: "../" + $0) }
let shared: [Target.Dependency] = deps.map { .product(name: $0, package: $0) }
let sharedInTests: [Target.Dependency] = (testDeps + macPackages).map { .product(name: $0, package: $0) }
let rules: [Target] = [
    .target(name: "AdminLogFacts", dependencies: ["SharedCore"]),
    .testTarget(name: "AdminLogFactsTests", dependencies: ["AdminLogFacts", "SharedCore"]),
    .target(name: "AppRecovery", dependencies: ["CrashSignalMarker", "PlatformServices", "SharedCore"]),
    .testTarget(name: "AppRecoveryTests", dependencies: ["AppRecovery", "SharedCore"] + markerChild),
    .target(name: "NotificationRules", dependencies: ["PlatformServices", "SharedCore"]),
    .testTarget(name: "NotificationRulesTests", dependencies: ["NotificationRules", .product(name: "AccountTestSupport", package: "TelegramContext"), "PlatformServices", "SharedCore"]),
    .target(name: "NotificationsCore", dependencies: ["NotificationRules", "PlatformServices", .product(name: "LoomApp", package: "Loom")] + notificationDeps.map { .product(name: $0, package: $0) }),
    .testTarget(name: "NotificationsCoreTests", dependencies: ["NotificationsCore", .product(name: "AccountTestSupport", package: "TelegramContext"), "PlatformServices"] + ["HiddenChats", "SharedCore", "TelegramContext", "TelegramTheme"].map { .product(name: $0, package: $0) }),
]
let screens: [Target] = [
    .target(
        name: "FeatureScreensUI",
        dependencies: [
            "AdminLogFacts", "AppRecovery", "NotificationsCore", "PollDraftRules",
            .product(name: "ChatPermissions", package: "ChatModeTypes"),
            .product(name: "LockdownDialogs", package: "LockdownMode"),
            .product(name: "LoomApp", package: "Loom"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "PeerDisplayName", package: "TelegramUtils"),
            .product(name: "RichTextEditorCore", package: portableOnly ? "TelegramEngine" : "RichTextEditor"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
        ] + shared,
        path: "Sources/FeatureScreensUI",
        exclude: ["Loom"],
        plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    .testTarget(
        name: "FeatureScreensUITests",
        dependencies: [
            "FeatureScreensUI",
            .product(name: "AccountTestSupport", package: "TelegramContext"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            .product(name: "TelegramUtils", package: "TelegramUtils"),
            .product(name: "UITestSupport", package: "TelegramUtils"),
        ] + macTests + sharedInTests + (drawsPictures ? [.product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "LoomRenderer", package: "Loom")] : []),
        path: "Tests/FeatureScreensUITests",
        exclude: portableOnly ? ["CrashRecoveryUI/CrashMarkerTests.swift", "MediaRecorderUI/VideoRecorderPreviewTests.swift"] : [],
        swiftSettings: drawsPictures ? [.define("DRAWS_PICTURES")] : [],
        linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))] + (portableOnly ? [] : [.unsafeFlags(["-L", Context.packageDirectory + "/../../core-xprojects/libopus/build/libopus/lib"]), .linkedLibrary("opus")])),
]

package = Package(
    name: "FeatureScreensUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "FeatureScreensUI", targets: ["FeatureScreensUI"]),
        .library(name: "NotificationsCore", targets: ["NotificationsCore"]),
    ],
    dependencies: [
        .package(name: "LockdownMode", path: "../LockdownMode"),
        .package(name: "Loom", path: "../Loom"),
        editor,
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ] + named + (drawsPictures ? [.package(name: "LoomDesktop", path: "../Loom/Devkit/desktop")] : []),
    targets: (portableOnly ? crashSignalMarker : macCrashSignalMarker) + pollDraftTargets + rules + screens
)
} else {
package = Package(name: "FeatureScreensUI", dependencies: [.package(name: "TelegramRust", path: "../TelegramRust")], targets: crashSignalMarker + pollDraftTargets + [
    .target(name: "FeatureScreensUI", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")], path: "Sources/FeatureScreensUI/Portable"),
    .testTarget(name: "FeatureScreensUITests", dependencies: ["FeatureScreensUI"], path: "Tests/FeatureScreensUITests/Portable"),
])
}
