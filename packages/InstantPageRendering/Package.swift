// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
package = Package(name: "InstantPageRendering", targets: [
    .target(name: "InstantPageRendering", path: "Sources/InstantPageRendering/TextStyle"),
    .testTarget(name: "InstantPageRenderingTests", dependencies: ["InstantPageRendering"],
                path: "Tests/InstantPageRenderingTests/TextStyle"),
])
} else {
package = Package(
    name: "InstantPageRendering",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InstantPageRendering", targets: ["InstantPageRendering"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "TelegramXPC", path: "../TelegramXPC"),
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"), .package(name: "InputView", path: "../InputView"),
    ],
    targets: [
        .target(
            name: "InstantPageRendering",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
                .product(name: "CodeHighlightXPC", package: "TelegramXPC"),
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"), .product(name: "InputView", package: "InputView"),
            ]),
        .testTarget(
            name: "InstantPageRenderingTests",
            dependencies: [
                "InstantPageRendering",
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "CodeHighlightXPC", package: "TelegramXPC"),
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]),
    ]
)
}
