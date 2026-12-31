// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let inputTextLoom: [Target.Dependency] = [.product(name: "LoomApp", package: "Loom"), .product(name: "LoomUI", package: "Loom")]
let loom = inputTextLoom + [.product(name: "LoomCore", package: "Loom")]
let sharedCore: Target.Dependency = .product(name: "SharedCore", package: "SharedCore")
let rust: Target.Dependency = .product(name: "TelegramRust", package: "TelegramRust")

let package: Package
if portableOnly && Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false {
package = Package(
    name: "InputView",
    products: ["ChatInputText", "InputView"].map { .library(name: $0, targets: [$0]) },
    dependencies: [.package(name: "TelegramHelpers", path: "../TelegramHelpers"), .package(name: "Loom", path: "../Loom"), .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "SharedCore", path: "../SharedCore"), .package(name: "Strings", path: "../Strings"), .package(name: "TelegramRust", path: "../TelegramRust")],
    targets: [
        .target(name: "ChatInputText", dependencies: inputTextLoom + [sharedCore, .product(name: "LoomSignalBridge", package: "SharedCore"), rust]),
        .target(name: "InputView", dependencies: ["ChatInputText"] + loom + [sharedCore], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "InputViewTests", dependencies: ["InputView", "ChatInputText", .product(name: "TelegramHelpers", package: "TelegramHelpers")] + loom + [sharedCore, .product(name: "LoomSignalBridge", package: "SharedCore"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "Colors", package: "Strings")], exclude: ["Portable/DateWithTimeTests.swift"]),
    ])
} else if portableOnly {
package = Package(name: "InputView", dependencies: [.package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")], targets: [
    .target(name: "InputView", dependencies: ["PlatformServices", rust], path: "Sources/ChatInputText/Portable"),
    .testTarget(name: "InputViewTests", dependencies: ["InputView", "PlatformServices"], path: "Tests/InputViewTests/Portable"),
])
} else {
package = Package(
    name: "InputView",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InputView", targets: ["InputView"]),
        .library(name: "ChatInputText", targets: ["ChatInputText"]),
    ],
    dependencies: [
        .package(name: "TelegramHelpers", path: "../TelegramHelpers"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(
            name: "ChatInputText",
            dependencies: inputTextLoom + [sharedCore, rust]),
        .target(
            name: "InputView",
            dependencies: [
                "ChatInputText",
            ] + loom + [sharedCore],
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InputViewTests",
            dependencies: ["InputView", "ChatInputText", .product(name: "TelegramHelpers", package: "TelegramHelpers"), .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")],
            exclude: ["Portable/DateWithTimeTests.swift"]),
    ]
)
}
