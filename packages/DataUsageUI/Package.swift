// swift-tools-version:5.9

import PackageDescription

let platformServices: Package.Dependency = .package(name: "PlatformServices", path: "../PlatformServices")
let dataUsageRules: [Target] = [
    .target(name: "DataUsageRules", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
    .testTarget(name: "DataUsageRulesTests", dependencies: ["DataUsageRules", .product(name: "PlatformServices", package: "PlatformServices")]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
let package: Package
if portableOnly && !hasEngine {
package = Package(
    name: "DataUsageUI",
    products: [.library(name: "DataUsageRules", targets: ["DataUsageRules"])],
    dependencies: [platformServices],
    targets: dataUsageRules
)
} else {
let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("HiddenChats", "../HiddenChats"),
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMedia", "../TelegramMedia"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"), ("TelegramRust", "../TelegramRust"),
]

package = Package(
    name: "DataUsageUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "DataUsageUI", targets: ["DataUsageUI"]),
        .library(name: "DataUsageRules", targets: ["DataUsageRules"]),
    ],
    dependencies: [
        platformServices,
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: dataUsageRules + [
        .target(
            name: "DataUsageUI",
            dependencies: [
                "DataUsageRules",
                .product(name: "MessageTypes", package: "ChatModeTypes"), .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/DataUsageUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "DataUsageUITests",
            dependencies: [
                "DataUsageUI",
                .product(name: "AccountTestSupport", package: "TelegramContext"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomUI", package: "Loom"),
            ], linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
    ]
)
}
