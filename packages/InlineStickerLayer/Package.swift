// swift-tools-version:5.9

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let deps: [(String, String)] = [
    ("TelegramUtils", "../TelegramUtils"),
    ("LottiePlayer", "../LottiePlayer"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
]

let inlineStickers: Target = .target(
    name: "InlineStickers",
    dependencies: [
        .product(name: "SharedCore", package: "SharedCore"),
    ])
let inlineStickersTests: Target = .testTarget(
    name: "InlineStickersTests",
    dependencies: ["InlineStickers", .product(name: "SharedCore", package: "SharedCore")])

let package = Package(
    name: "InlineStickerLayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InlineStickers", targets: ["InlineStickers"]),
        .library(name: "InlineText", targets: ["InlineText"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "InputView", path: "../InputView"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        inlineStickers,
        inlineStickersTests,
        .target(
            name: "InlineText",
            dependencies: [
                .product(name: "ChatInputText", package: "InputView"), .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
                .product(name: "LottiePlayer", package: "LottiePlayer"), .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "TelegramUtils", package: "TelegramUtils"),
            ]),
    ]
)

if portableOnly && Context.environment["TELEGRAM_ENGINE"]?.isEmpty != false {
package.platforms = nil
package.products = [.library(name: "InlineStickers", targets: ["InlineStickers"])]
package.dependencies = ["SharedCore"].map { .package(name: $0, path: "../" + $0) }
package.targets = [inlineStickers, inlineStickersTests]
}
