// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ComponentLab",
    platforms: [.macOS(.v10_15)],
    products: [
        .executable(name: "component-lab", targets: ["ComponentLab"]),
    ],
    dependencies: [
        .package(path: "../../packages/Loom"),
        .package(path: "../../packages/LoomTelegram"),
        .package(path: "../../packages/TGUIKit"),
        .package(path: "../../packages/LoomNative"),
        .package(path: "../../packages/ColorPalette"),
    ],
    targets: [
        .executableTarget(name: "ComponentLab", dependencies: [
            .product(name: "LoomUI", package: "Loom"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "LoomNative", package: "LoomNative"),
            "TGUIKit",
            "ColorPalette",
            "RevealOptions",
        ]),
        .target(name: "RevealOptions", dependencies: ["TGUIKit"], path: "Sources/RevealOptions"),
    ]
)
