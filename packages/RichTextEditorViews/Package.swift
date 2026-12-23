// swift-tools-version: 5.9
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package = Package(
    name: "RichTextEditorViews",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [
        .library(name: "RichTextEditorViews", targets: ["RichTextEditorViews"]),
    ],
    dependencies: portableOnly ? [] : [
        .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
        .package(name: "SwiftMath", path: "../SwiftMath"),
    ],
    targets: [
        .target(name: "EditorButtonLayout"),
        .testTarget(name: "EditorButtonLayoutTests", dependencies: ["EditorButtonLayout"]),
        .target(name: "EditorButtonColors"),
        .testTarget(name: "EditorButtonColorsTests", dependencies: ["EditorButtonColors"]),
        .target(name: "EditorTextGeometry"),
        .testTarget(name: "EditorTextGeometryTests", dependencies: ["EditorTextGeometry"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "RichTextEditorViews",
            dependencies: [
                "EditorButtonLayout",
                "EditorButtonColors",
                "EditorTextGeometry",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "ThemeInk", package: "TelegramTheme"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "RichTextEditorCore", package: "RichTextEditor"),
            ],
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "RichTextEditorViewsTests",
            dependencies: [
                "RichTextEditorViews",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "LoomAppKit", package: "LoomAppKit"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "RichTextEditorCore", package: "RichTextEditor"),
                .product(name: "PlatformFormulaMac", package: "PlatformMac"),
                .product(name: "SwiftMath", package: "SwiftMath"),
            ]),
    ])
)
