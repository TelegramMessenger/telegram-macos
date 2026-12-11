// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RichTextEditorViews",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "RichTextEditorViews", targets: ["RichTextEditorViews"]),
    ],
    dependencies: [
        .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
        .package(name: "SwiftMath", path: "../SwiftMath"),
    ],
    targets: [
        .target(
            name: "RichTextEditorViews",
            dependencies: [
                .product(name: "RichTextEditorCore", package: "RichTextEditor"),
            ]),
        .testTarget(
            name: "RichTextEditorViewsTests",
            dependencies: [
                "RichTextEditorViews",
                .product(name: "SwiftMath", package: "SwiftMath"),
            ]),
    ]
)
