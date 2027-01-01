// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasUI = !portableOnly || Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("TelegramTheme", "../TelegramTheme"),
]

let scene: [Target.Dependency] = ["Loom3D", "LoomCore", "LoomUI"].map { .product(name: $0, package: "Loom") }
let services = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices")
let client = Target.Dependency.product(name: "ModelPreviewCore", package: "TelegramXPC")

let targets: [Target] = [
    .target(name: "ModelPreviewPolicy"),
    .testTarget(name: "ModelPreviewPolicyTests", dependencies: ["ModelPreviewPolicy"]),
    .target(name: "ModelPreviewScene", dependencies: [services, .product(name: "TelegramRust", package: "TelegramRust")] + scene),
    .testTarget(name: "ModelPreviewSceneTests", dependencies: [
        .product(name: "LoomApp", package: "Loom"), client, "ModelPreviewScene", services,
        .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomGLTF", package: "Loom"),
    ] + scene),
]

let view: [Target.Dependency] = ["LoomApp", "LoomUI"].map { .product(name: $0, package: "Loom") }
let ui: [Target.Dependency] = view + [.product(name: "LoomCore", package: "Loom")] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) } + (portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : [])
let uiProducts: [Product] = hasUI ? [.library(name: "ModelPreviewUI", targets: ["ModelPreviewUI"])] : []
let uiPackages: [Package.Dependency] = hasUI ? [.package(name: "LoomTelegram", path: "../LoomTelegram")] + deps.map { .package(name: $0.0, path: $0.1) } : []
let uiTargets: [Target] = hasUI ? [
    .target(
        name: "ModelPreviewUI",
        dependencies: [
            client,
            "ModelPreviewPolicy",
            "ModelPreviewScene",
            .product(name: "PlatformServices", package: "PlatformServices"),
        ] + ui,
        path: "Sources/ModelPreviewUI",
        exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    .testTarget(
        name: "ModelPreviewUITests",
        dependencies: [
            client,
            "ModelPreviewScene",
            .product(name: "ModelPreviewServer", package: "TelegramXPC"),
            "ModelPreviewUI",
            .product(name: "PlatformServices", package: "PlatformServices"),
        ] + (portableOnly ? ui : view + [.product(name: "InputDataUI", package: "InputDataUI")]),
        path: "Tests/ModelPreviewUITests",
        exclude: portableOnly ? [] : ["ModelPreviewSharedViewTests.swift"]),
] : []

let package = Package(
    name: "ModelPreviewUI",
    platforms: [.macOS(.v10_13)],
    products: uiProducts,
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "TelegramXPC", path: "../TelegramXPC"),
    ] + uiPackages,
    targets: targets + uiTargets
)
