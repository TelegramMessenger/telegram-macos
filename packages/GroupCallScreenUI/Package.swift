// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("TelegramUtils", "../TelegramUtils"),
    ("LottiePlayer", "../LottiePlayer"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("CallVideoLayer", "../CallVideoLayer"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("HiddenChats", "../HiddenChats"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
]

let package = Package(
    name: "GroupCallScreenUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "GroupCallScreenUI", targets: ["GroupCallScreenUI"]),
    ],
    dependencies: [
        .package(path: "../ChatModeTypes"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"), .package(name: "InputView", path: "../InputView"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "LoomAppKit", path: "../LoomAppKit"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "TgVoipWebrtc", path: "../../submodules/tgcalls"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "GroupCallScreenUI",
            dependencies: [
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TgVoipWebrtc", package: "TgVoipWebrtc", condition: .when(platforms: [.macOS])),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/GroupCallScreenUI",
            exclude: ["Loom"],
            swiftSettings: [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"], .when(platforms: [.macOS]))], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "GroupCallScreenUITests",
            dependencies: [
                "GroupCallScreenUI",
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramCallsCore", package: "TelegramCallsCore"),
                .product(name: "LottiePlayer", package: "LottiePlayer"),
                .product(name: "TelegramUtils", package: "TelegramUtils"), .product(name: "UITestSupport", package: "TelegramUtils"), .product(name: "ThemeTestSupport", package: "TelegramTheme"),
                .product(name: "RepliesPeerIds", package: "TelegramUtils"),
                .product(name: "HiddenChats", package: "HiddenChats"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ], linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
    ]
)

if portableOnly {
    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
    let loom = FileManager.default.fileExists(atPath: here.appendingPathComponent("../Loom/Package.swift").standardized.path)
    if engine.isEmpty || !loom {
        package.platforms = nil
        package.products = []
        package.dependencies = [.package(name: "PlatformServices", path: "../PlatformServices")]
        package.targets = [
            .target(
                name: "GroupCallScreenUI",
                dependencies: [.product(name: "LoomApp", package: "Loom"), "PlatformServices"],
                path: "Sources/GroupCallScreenUI/Portable"),
            .testTarget(
                name: "GroupCallScreenUITests",
                dependencies: [.product(name: "LoomApp", package: "Loom"), "GroupCallScreenUI", "PlatformServices"],
                path: "Tests/GroupCallScreenUITests/Portable"),
        ]
    } else {
        let native = ["TgVoipWebrtc", "LoomAppKit"]
        package.dependencies.removeAll { native.contains($0.name ?? "") }
        package.dependencies.append(.package(name: "TelegramEngine", path: engine))
        for target in package.targets {
            target.dependencies = target.dependencies.filter {
                if case let .productItem(_, owner, _, _) = $0 { return !native.contains(owner ?? "") }
                return true
            } + ["SwiftSignalKit", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
        }
        for target in package.targets where target.name == "GroupCallScreenUITests" {
            target.exclude = ["GroupVideoCoverageTests.swift", "PushToTalk"]
        }
    }
}
