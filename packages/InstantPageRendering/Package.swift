// swift-tools-version:5.9

import PackageDescription

#if !os(macOS)
let package = Package(name: "InstantPageRendering", targets: [
    .target(name: "InstantPageRendering", path: "Sources/InstantPageRendering/TextStyle"),
    .testTarget(name: "InstantPageRenderingTests", dependencies: ["InstantPageRendering"],
                path: "Tests/InstantPageRenderingTests/TextStyle"),
])
#else
let package = Package(
    name: "InstantPageRendering",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InstantPageRendering", targets: ["InstantPageRendering"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "TelegramXPC", path: "../TelegramXPC"),
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "ChatModeTypes", path: "../ChatModeTypes"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "TelegramUtils", path: "../TelegramUtils"),
    ],
    targets: [
        .target(
            name: "InstantPageRendering",
            dependencies: [
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "CodeHighlightXPC", package: "TelegramXPC"),
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
            ]),
        .testTarget(
            name: "InstantPageRenderingTests",
            dependencies: [
                "InstantPageRendering",
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "CodeHighlightXPC", package: "TelegramXPC"),
                .product(name: "SharedCore", package: "SharedCore"),
            ]),
    ]
)
#endif
