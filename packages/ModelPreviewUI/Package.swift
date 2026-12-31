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
let bulk: [Target.Dependency] = []
#else
let isolation: [Target.Dependency] = []
let checks: [Target.Dependency] = []
let bulk: [Target.Dependency] = hasUI ? [.product(name: "IsolatedBulk", package: "PlatformMac", condition: .when(platforms: [.macOS]))] : []
#endif

let targets: [Target] = [
    .target(name: "ModelPreviewPolicy"),
    .target(name: "ModelPreviewMessages", dependencies: [
        "ModelPreviewPolicy", services, .product(name: "LoomModelPayload", package: "Loom"),
    ]),
    .target(name: "ModelPreviewGLTF", dependencies: [
        "ModelPreviewMessages", "ModelPreviewReaders", services, .product(name: "LoomGLTF", package: "Loom"),
    ]),
    .testTarget(name: "ModelPreviewMessagesTests", dependencies: [
        "ModelPreviewMessages", "ModelPreviewGLTF", "ModelPreviewPolicy", "ModelPreviewReaders", services,
    ] + isolation + checks),
    .testTarget(name: "ModelPreviewPolicyTests", dependencies: ["ModelPreviewPolicy"]),
    .target(name: "ModelPreviewReaders", dependencies: [
        .product(name: "LoomModelPayload", package: "Loom"),
        .product(name: "TelegramRust", package: "TelegramRust"),
    ]),
    .testTarget(name: "ModelPreviewReadersTests", dependencies: [
        "ModelPreviewReaders",
        .product(name: "BoundedInflate", package: "BoundedInflate"),
        .product(name: "LoomGLTF", package: "Loom"),
        .product(name: "LoomModelPayload", package: "Loom"),
    ], exclude: ["Fixtures"]),
    .target(name: "ModelPreviewCore", dependencies: [
        "ModelPreviewPolicy", "ModelPreviewMessages", services,
        .product(name: "ContentDigest", package: "BoundedInflate"),
        .product(name: "LoomModelPayload", package: "Loom"),
    ] + bulk),
    .testTarget(name: "ModelPreviewClientTests", dependencies: [
        "ModelPreviewCore", services,
    ] + bulk),
    .target(name: "ModelPreviewScene", dependencies: [services, .product(name: "TelegramRust", package: "TelegramRust")] + scene),
    .testTarget(name: "ModelPreviewSceneTests", dependencies: [
        .product(name: "LoomApp", package: "Loom"), "ModelPreviewCore", "ModelPreviewGLTF", "ModelPreviewScene", services, .product(name: "LoomCompiler", package: "Loom"),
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
            "ModelPreviewUI",
            .product(name: "PlatformServices", package: "PlatformServices"),
        ] + (portableOnly ? ui : view),
        path: "Tests/ModelPreviewUITests",
        exclude: portableOnly ? [] : ["ModelPreviewSharedViewTests.swift"]),
] : []

let macProducts: [Product] = portableOnly ? [] : [.library(name: "ModelPreviewImport", targets: ["ModelPreviewImport"])]
let macPackages: [Package.Dependency] = bulk.isEmpty ? [] : [.package(name: "PlatformMac", path: "../PlatformMac")]
let macTargets: [Target] = portableOnly ? [] : [
    .target(
        name: "ModelPreviewImport",
        dependencies: [
            "ModelPreviewCore",
            "ModelPreviewReaders",
            .product(name: "IsolatedXPC", package: "PlatformMac"),
            .product(name: "PlatformRasterMac", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            "ModelPreviewGLTF",
        ],
        path: "Sources/ModelPreviewImport"),
    .testTarget(
        name: "ModelPreviewCoreTests",
        dependencies: ["ModelPreviewCore", "ModelPreviewImport", "ModelPreviewReaders", .product(name: "BoundedInflate", package: "BoundedInflate"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "Loom3D", package: "Loom")],
        path: "Tests/ModelPreviewCoreTests",
        exclude: ["Fixtures"]),
]

let package = Package(
    name: "ModelPreviewUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ModelPreviewMessages", targets: ["ModelPreviewMessages"]),
        .library(name: "ModelPreviewCore", targets: ["ModelPreviewCore"]),
        .library(name: "ModelPreviewGLTF", targets: ["ModelPreviewGLTF"]),
    ] + uiProducts + macProducts,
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
    "ModelPreviewMessages", "ModelPreviewGLTF", services,
] + isolation))
#endif
