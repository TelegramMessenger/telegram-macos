// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

let draftTargets: [Target] = [
    .target(name: "PollDraftRules"),
    .testTarget(name: "PollDraftRulesTests", dependencies: ["PollDraftRules"]),
]

let package: Package
if portableOnly && !hasEngine {
package = Package(name: "PollResultsUI", targets: draftTargets)
} else {
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
]

package = Package(
    name: "PollResultsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PollResultsUI", targets: ["PollResultsUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputView", path: "../InputView"),
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PollResultsUI",
            dependencies: [
                "PollDraftRules",
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PollResultsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "PollResultsUITests",
            dependencies: [
                "PollResultsUI",
                .product(name: "LoomApp", package: "Loom"), .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "InputView", package: "InputView"),
            ],
            path: "Tests/PollResultsUITests"),
    ] + draftTargets
)
}
