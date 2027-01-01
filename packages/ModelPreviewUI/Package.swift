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

let client = Target.Dependency.product(name: "ModelPreviewCore", package: "TelegramXPC")
let engine: [Target.Dependency] = ["Loom3D", "LoomApp", "LoomCore", "LoomUI"].map { .product(name: $0, package: "Loom") }
let ui: [Target.Dependency] = engine + [client, .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramRust", package: "TelegramRust")]
    + deps.map { .product(name: $0.0, package: $0.0) } + (portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : [])
let targets: [Target] = hasUI ? [
    .target(name: "GalleryModels", dependencies: ui, exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    .testTarget(name: "GalleryModelsTests", dependencies: [
        "GalleryModels", .product(name: "LoomGLTF", package: "Loom"), .product(name: "ModelPreviewServer", package: "TelegramXPC"),
    ] + ui, exclude: portableOnly ? [] : ["ModelPreviewSharedViewTests.swift"]),
] : []

let package = Package(
    name: "ModelPreviewUI",
    platforms: [.macOS(.v10_13)],
    products: hasUI ? [.library(name: "ModelPreviewUI", targets: ["GalleryModels"])] : [],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "TelegramXPC", path: "../TelegramXPC"),
    ] + (hasUI ? [.package(name: "LoomTelegram", path: "../LoomTelegram")] + deps.map { .package(name: $0.0, path: $0.1) } : []),
    targets: targets
)
