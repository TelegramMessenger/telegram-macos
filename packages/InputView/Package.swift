// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let loom: [Target.Dependency] = [.product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom")]
let sharedCore: Target.Dependency = .product(name: "SharedCore", package: "SharedCore")

let package: Package
if portableOnly && Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false {
package = Package(
    name: "InputView",
    products: ["ChatInputText", "InputView"].map { .library(name: $0, targets: [$0]) },
    dependencies: [.package(name: "Loom", path: "../Loom"), .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "SharedCore", path: "../SharedCore")],
    targets: [
        .target(name: "ChatInputText", dependencies: loom + [sharedCore, .product(name: "LoomSignalBridge", package: "SharedCore")]),
        .target(name: "InputView", dependencies: ["ChatInputText"] + loom + [sharedCore], exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "ChatInputTextTests", dependencies: ["ChatInputText", sharedCore] + loom, path: "Tests/InputViewTests",
                    sources: ["ComposerDraftEqualityTests.swift", "ComposerRandomEditsTests.swift", "DatesInMessagesTests.swift", "JoinedTextTests.swift"]),
    ])
} else if portableOnly {
package = Package(name: "InputView", dependencies: [.package(name: "PlatformServices", path: "../PlatformServices")], targets: [
    .target(name: "InputView", dependencies: ["PlatformServices"], path: "Sources/ChatInputText/Portable"),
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
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "ChatInputText",
            dependencies: loom + [sharedCore]),
        .target(
            name: "InputView",
            dependencies: [
                "ChatInputText",
            ] + loom + [sharedCore],
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InputViewTests",
            dependencies: ["InputView", "ChatInputText", .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "LoomUI", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")]),
    ]
)
}
