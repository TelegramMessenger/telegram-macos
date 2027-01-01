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
#if os(Linux) || os(Windows)
let isolation: [Target.Dependency] = [.product(name: "IsolatedProcess", package: "PlatformIsolation")]
let checks: [Target.Dependency] = [.product(name: "IsolatedServiceChecks", package: "PlatformIsolation")]
#else
let isolation: [Target.Dependency] = []
let checks: [Target.Dependency] = []
#endif

let macServer: [Target.Dependency] = portableOnly ? [] : ["IsolatedXPC", "PlatformRasterMac"].map { .product(name: $0, package: "PlatformMac") }

let targets: [Target] = [
    .target(name: "ModelPreviewPolicy"),
    .target(name: "ModelPreviewServer", dependencies: [
        "ModelPreviewCore", services,
        .product(name: "LoomGLTF", package: "Loom"),
        .product(name: "TelegramRust", package: "TelegramRust"),
    ] + macServer, exclude: portableOnly ? ["ModelPreviewImportService.swift"] : []),
    .testTarget(name: "ModelPreviewMessagesTests", dependencies: [
        "ModelPreviewCore", "ModelPreviewServer", services, .product(name: "LoomGLTF", package: "Loom"),
    ] + isolation + checks),
    .testTarget(name: "ModelPreviewPolicyTests", dependencies: ["ModelPreviewPolicy"]),
    .testTarget(name: "ModelPreviewReadersTests", dependencies: [
        "ModelPreviewServer",
        .product(name: "BoundedInflate", package: "BoundedInflate"),
        .product(name: "LoomGLTF", package: "Loom"),
        .product(name: "LoomModelPayload", package: "Loom"),
    ], exclude: ["Fixtures"]),
    .target(name: "ModelPreviewCore", dependencies: [
        services,
        .product(name: "ContentDigest", package: "BoundedInflate"),
        .product(name: "LoomModelPayload", package: "Loom"),
    ]),
    .testTarget(name: "ModelPreviewClientTests", dependencies: ["ModelPreviewCore", "ModelPreviewServer", services]),
    .target(name: "ModelPreviewScene", dependencies: [services, .product(name: "TelegramRust", package: "TelegramRust")] + scene),
    .testTarget(name: "ModelPreviewSceneTests", dependencies: [
        .product(name: "LoomApp", package: "Loom"), "ModelPreviewCore", "ModelPreviewScene", services,
        .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomGLTF", package: "Loom"),
    ] + scene),
]

let view: [Target.Dependency] = ["LoomApp", "LoomUI"].map { .product(name: $0, package: "Loom") }
let ui: [Target.Dependency] = view + [.product(name: "LoomCore", package: "Loom")] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) } + (portableOnly ? [.product(name: "LoomSignalBridge", package: "SharedCore")] : [])
let uiProducts: [Product] = hasUI ? [.library(name: "ModelPreviewUI", targets: ["ModelPreviewUI", "ModelPreviewCore"])] : []
let uiPackages: [Package.Dependency] = hasUI ? [.package(name: "LoomTelegram", path: "../LoomTelegram")] + deps.map { .package(name: $0.0, path: $0.1) } : []
let uiTargets: [Target] = hasUI ? [
    .target(
        name: "ModelPreviewUI",
        dependencies: [
            "ModelPreviewCore",
            "ModelPreviewPolicy",
            "ModelPreviewScene",
            .product(name: "PlatformServices", package: "PlatformServices"),
        ] + ui,
        path: "Sources/ModelPreviewUI",
        exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    .testTarget(
        name: "ModelPreviewUITests",
        dependencies: [
            "ModelPreviewCore",
            "ModelPreviewScene",
            "ModelPreviewServer",
            "ModelPreviewUI",
            .product(name: "PlatformServices", package: "PlatformServices"),
        ] + (portableOnly ? ui : view + [.product(name: "InputDataUI", package: "InputDataUI")]),
        path: "Tests/ModelPreviewUITests",
        exclude: portableOnly ? [] : ["ModelPreviewSharedViewTests.swift"]),
] : []

let macPackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "PlatformMac", path: "../PlatformMac")]
let macTargets: [Target] = portableOnly ? [] : [
    .testTarget(
        name: "ModelPreviewCoreTests",
        dependencies: ["ModelPreviewCore", "ModelPreviewServer", .product(name: "BoundedInflate", package: "BoundedInflate"), .product(name: "LoomGLTF", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "Loom3D", package: "Loom")],
        path: "Tests/ModelPreviewCoreTests",
        exclude: ["Fixtures"]),
]

let package = Package(
    name: "ModelPreviewUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ModelPreviewCore", targets: ["ModelPreviewCore"]),
        .library(name: "ModelPreviewServer", targets: ["ModelPreviewServer"]),
    ] + uiProducts,
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ] + uiPackages + macPackages,
    targets: targets + uiTargets + macTargets
)

#if os(Linux) || os(Windows)
package.dependencies.append(.package(name: "PlatformIsolation", path: "../PlatformIsolation"))
package.products.append(.executable(name: "ModelPreviewService", targets: ["ModelPreviewService"]))
package.targets.append(.executableTarget(name: "ModelPreviewService", dependencies: [
    "ModelPreviewCore", "ModelPreviewServer", services,
] + isolation))
#endif
