// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LoomLab",
    platforms: [.macOS(.v10_15)],
    dependencies: [
        .package(path: "../../packages/Loom"),
        .package(path: "../../packages/LoomTelegram"),
        .package(path: "../../packages/LoomTelegramAPI"),
        .package(path: "../../packages/LoomPlugins"),
        .package(path: "../../packages/AssistantStudio"),
        .package(path: "../../packages/TGUIKit"),
        .package(path: "../../packages/LoomNative"),
        .package(path: "../../packages/LoomStore"),
    ],
    targets: [
        .executableTarget(name: "LoomLab", dependencies: [
            .product(name: "LoomBenchSupport", package: "Loom"),
            .product(name: "LoomGalleryDemos", package: "Loom"),
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "Loom2D", package: "Loom"),
            .product(name: "Loom3D", package: "Loom"),
            .product(name: "LoomGLTF", package: "Loom"),
            .product(name: "LoomAudio", package: "Loom"),
            .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
            .product(name: "LoomTelegramLab", package: "LoomTelegramAPI"),
            "LoomPlugins",
            .product(name: "AssistantStudioLab", package: "AssistantStudio"),
            .product(name: "LoomNative", package: "LoomNative"),
            "TGUIKit",
            "LoomStore",
        ]),
    ]
)
