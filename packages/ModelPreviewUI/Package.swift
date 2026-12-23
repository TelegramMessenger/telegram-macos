// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("TelegramTheme", "../TelegramTheme"),
]

let package = Package(
    name: "ModelPreviewUI",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [
        .library(name: "ModelPreviewUI", targets: ["ModelPreviewUI", "ModelPreviewCore"]),
        .library(name: "ModelPreviewCore", targets: ["ModelPreviewCore"]),
        .library(name: "ModelPreviewImport", targets: ["ModelPreviewImport"]),
    ],
    dependencies: portableOnly ? [] : [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "PlatformMac", path: "../PlatformMac"), .package(name: "PlatformServices", path: "../PlatformServices"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "ModelPreviewPolicy"),
        .testTarget(name: "ModelPreviewPolicyTests", dependencies: ["ModelPreviewPolicy"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "ModelPreviewCore",
            dependencies: [
                "ModelPreviewPolicy",
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "LoomModelPayload", package: "Loom"),
                .product(name: "IsolatedXPC", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/ModelPreviewCore"),
        .target(
            name: "ModelPreviewImport",
            dependencies: [
                "ModelPreviewCore",
                .product(name: "IsolatedXPC", package: "PlatformMac"),
                .product(name: "PlatformModelMac", package: "PlatformMac"),
                .product(name: "PlatformRasterMac", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LoomGLTF", package: "Loom"),
                .product(name: "LoomWireBytes", package: "Loom"),
            ],
            path: "Sources/ModelPreviewImport",
            linkerSettings: [
                .linkedFramework("SceneKit"),
                .linkedFramework("ModelIO"),
            ]),
        .target(
            name: "ModelPreviewUI",
            dependencies: [
                "ModelPreviewCore",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ModelPreviewUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ModelPreviewUITests",
            dependencies: [
                "ModelPreviewCore",
                "ModelPreviewUI",
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/ModelPreviewUITests"),
        .testTarget(
            name: "ModelPreviewCoreTests",
            dependencies: ["ModelPreviewCore", "ModelPreviewImport", .product(name: "IsolatedXPC", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "Loom3D", package: "Loom")],
            path: "Tests/ModelPreviewCoreTests",
            exclude: ["Fixtures"]),
    ])
)
