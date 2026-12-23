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

let services = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices")
#if os(Linux) || os(Windows)
let isolation: [Target.Dependency] = [.product(name: "IsolatedProcess", package: "PlatformIsolation")]
#else
let isolation: [Target.Dependency] = []
#endif

let package = Package(
    name: "ModelPreviewUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ModelPreviewMessages", targets: ["ModelPreviewMessages"]),
    ] + (portableOnly ? [] : [
        .library(name: "ModelPreviewUI", targets: ["ModelPreviewUI", "ModelPreviewCore"]),
        .library(name: "ModelPreviewCore", targets: ["ModelPreviewCore"]),
        .library(name: "ModelPreviewImport", targets: ["ModelPreviewImport"]),
    ]),
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ] + (portableOnly ? [] : [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
    ] + deps.map { .package(name: $0.0, path: $0.1) }),
    targets: [
        .target(name: "ModelPreviewPolicy"),
        .target(name: "ModelPreviewMessages", dependencies: [
            "ModelPreviewPolicy", services, .product(name: "LoomModelPayload", package: "Loom"),
        ]),
        .target(name: "ModelPreviewGLTF", dependencies: [
            "ModelPreviewMessages", services, .product(name: "LoomGLTF", package: "Loom"),
        ]),
        .testTarget(name: "ModelPreviewMessagesTests", dependencies: [
            "ModelPreviewMessages", "ModelPreviewGLTF", "ModelPreviewPolicy", services, .product(name: "Loom3D", package: "Loom"),
        ] + isolation),
        .testTarget(name: "ModelPreviewPolicyTests", dependencies: ["ModelPreviewPolicy"]),
        .target(name: "ModelPreviewReaders", dependencies: [
            .product(name: "LoomModelPayload", package: "Loom"),
        ]),
        .testTarget(name: "ModelPreviewReadersTests", dependencies: [
            "ModelPreviewReaders",
            .product(name: "LoomGLTF", package: "Loom"),
            .product(name: "LoomModelPayload", package: "Loom"),
        ], exclude: ["Fixtures"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "ModelPreviewCore",
            dependencies: [
                "ModelPreviewPolicy",
                "ModelPreviewMessages",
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
                "ModelPreviewReaders",
                .product(name: "IsolatedXPC", package: "PlatformMac"),
                .product(name: "PlatformRasterMac", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                "ModelPreviewGLTF",
            ],
            path: "Sources/ModelPreviewImport"),
        .target(
            name: "ModelPreviewUI",
            dependencies: [
                "ModelPreviewCore",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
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

#if os(Linux) || os(Windows)
package.dependencies.append(.package(name: "PlatformIsolation", path: "../PlatformIsolation"))
package.products.append(.executable(name: "ModelPreviewService", targets: ["ModelPreviewService"]))
package.targets.append(.executableTarget(name: "ModelPreviewService", dependencies: [
    "ModelPreviewMessages", "ModelPreviewGLTF", services,
] + isolation))
#endif
