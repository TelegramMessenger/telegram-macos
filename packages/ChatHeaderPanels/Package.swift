// swift-tools-version:5.9

import PackageDescription
import Foundation

let platformServices: Package.Dependency = .package(name: "PlatformServices", path: "../PlatformServices")
let loom: Package.Dependency = .package(name: "Loom", path: "../Loom")
let headerTargets: [Target] = [
    .target(name: "CaptureRegions"),
    .testTarget(name: "CaptureRegionsTests", dependencies: ["CaptureRegions"]),
    .target(name: "CaptureExclusion", dependencies: ["CaptureRegions", .product(name: "LoomGeometry", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices")]),
    .testTarget(name: "CaptureExclusionTests", dependencies: ["CaptureExclusion", .product(name: "PlatformServices", package: "PlatformServices")]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly || Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false {
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("ChatCore", "../ChatCore"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("HiddenChats", "../HiddenChats"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("NeuralActivityViews", "../NeuralActivityViews"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
]

package = Package(
    name: "ChatHeaderPanels",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatHeaderPanels", targets: ["ChatHeaderPanels"]),
        .library(name: "CaptureExclusion", targets: ["CaptureExclusion"]),
    ],
    dependencies: [
        platformServices,
        loom,
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: headerTargets + [
        .target(
            name: "ChatHeaderPanels",
            dependencies: [
                "CaptureExclusion",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PeerPresenceRefresh", package: "TelegramUtils"), .product(name: "ChatInputText", package: "InputView"),
            ] + deps.map { .product(name: $0.0, package: $0.0) },
            path: "Sources/ChatHeaderPanels"
        ),
        .testTarget(
            name: "ChatHeaderPanelsTests",
            dependencies: [
                "ChatHeaderPanels",
                .product(name: "ChatCore", package: "ChatCore"),
                .product(name: "InlineStickerLayer", package: "InlineStickerLayer"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]
        ),
    ]
)
} else {
package = Package(
    name: "ChatHeaderPanels",
    products: [
        .library(name: "CaptureExclusion", targets: ["CaptureExclusion"]),
    ],
    dependencies: [loom, platformServices],
    targets: headerTargets
)
}
