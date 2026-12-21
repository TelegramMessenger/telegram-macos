// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RichTextEditorViews",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "RichTextEditorViews", targets: ["RichTextEditorViews"]),
    ],
    dependencies: [
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
        .package(name: "SwiftMath", path: "../SwiftMath"),
    ],
    targets: [
        .target(
            name: "RichTextEditorViews",
            dependencies: [
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "ThemeInk", package: "TelegramTheme"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "RichTextEditorCore", package: "RichTextEditor"),
            ],
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "RichTextEditorViewsTests",
            dependencies: [
                "RichTextEditorViews",
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "RichTextEditorCore", package: "RichTextEditor"),
                .product(name: "SwiftMath", package: "SwiftMath"),
            ]),
    ]
)
