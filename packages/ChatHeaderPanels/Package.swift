// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if !portableOnly {
let deps: [(String, String)] = [
    ("PlatformServices", "../PlatformServices"),
    ("SharedCore", "../SharedCore"),
    ("ChatCore", "../ChatCore"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("HTMLBubbles", "../HTMLBubbles"),
    ("HiddenChats", "../HiddenChats"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("NeuralActivityViews", "../NeuralActivityViews"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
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
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "HeaderStackFacts"),
        .testTarget(name: "HeaderStackFactsTests", dependencies: ["HeaderStackFacts"]),
        .target(name: "CaptureRegions"),
        .testTarget(name: "CaptureRegionsTests", dependencies: ["CaptureRegions"]),
        .target(name: "PinnedPreviewReuse"),
        .testTarget(name: "PinnedPreviewReuseTests", dependencies: ["PinnedPreviewReuse"]),
        .target(
            name: "ChatHeaderPanels",
            dependencies: [
                "CaptureRegions",
                "HeaderStackFacts",
                "PinnedPreviewReuse",
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "PeerPresenceRefresh", package: "TelegramUtils"), .product(name: "InputView", package: "InputView"),
            ] + deps.map { .product(name: $0.0, package: $0.0) },
            path: "Sources/ChatHeaderPanels"
        ),
        .testTarget(
            name: "ChatHeaderPanelsTests",
            dependencies: [
                "ChatHeaderPanels",
                .product(name: "LoomAppKit", package: "LoomAppKit"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]
        ),
    ]
)
} else {
package = Package(
    name: "ChatHeaderPanels",
    dependencies: [.package(path: "../PlatformServices")],
    targets: [
        .target(name: "ChatHeaderPanels", dependencies: ["CaptureRegions", "PlatformServices"],
                path: "Sources/ChatHeaderPanels/CaptureExclusion"),
        .testTarget(name: "ChatHeaderPanelsTests", dependencies: ["ChatHeaderPanels", "PlatformServices"],
                    path: "Tests/ChatHeaderPanelsTests/CaptureExclusion"),
        .target(name: "HeaderStackFacts"),
        .testTarget(name: "HeaderStackFactsTests", dependencies: ["HeaderStackFacts"]),
        .target(name: "CaptureRegions"),
        .testTarget(name: "CaptureRegionsTests", dependencies: ["CaptureRegions"]),
        .target(name: "PinnedPreviewReuse"),
        .testTarget(name: "PinnedPreviewReuseTests", dependencies: ["PinnedPreviewReuse"]),
    ]
)
}
