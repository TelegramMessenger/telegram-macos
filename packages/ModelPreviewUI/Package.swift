// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let deps = [("SharedCore", "../SharedCore"), ("InputDataUI", "../InputDataUI")]

let package = Package(
    name: "ModelPreviewUI",
    platforms: [.macOS(.v10_13)],
    products: portableOnly ? [] : [
        .library(name: "ModelPreviewUI", targets: ["ModelPreviewUI", "ModelPreviewCore"]),
        .library(name: "ModelPreviewImport", targets: ["ModelPreviewImport"]),
    ],
    dependencies: portableOnly ? [] : [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "ModelPreviewPolicy"),
        .testTarget(name: "ModelPreviewPolicyTests", dependencies: ["ModelPreviewPolicy"]),
    ] + (portableOnly ? [] : [
        .target(
            name: "ModelPreviewCore",
            dependencies: [
                "ModelPreviewPolicy",
                .product(name: "LoomModelPayload", package: "Loom"),
                .product(name: "LoomPayloadTransport", package: "Loom"),
            ],
            path: "Sources/ModelPreviewCore",
            linkerSettings: [.linkedFramework("SceneKit")]),
        .target(
            name: "ModelPreviewImport",
            dependencies: [
                "ModelPreviewCore",
                .product(name: "LoomPayloadTransport", package: "Loom"),
                .product(name: "LoomGLTF", package: "Loom"),
                .product(name: "LoomWireBytes", package: "Loom"),
            ],
            path: "Sources/ModelPreviewImport",
            linkerSettings: [.linkedFramework("SceneKit"), .linkedFramework("ModelIO")]),
        .target(
            name: "ModelPreviewUI",
            dependencies: [
                "ModelPreviewCore",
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
                .product(name: "LoomPayloadTransport", package: "Loom"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
            ],
            path: "Tests/ModelPreviewUITests"),
        .testTarget(
            name: "ModelPreviewCoreTests",
            dependencies: ["ModelPreviewCore", "ModelPreviewImport", .product(name: "LoomPayloadTransport", package: "Loom"), .product(name: "Loom3D", package: "Loom")],
            path: "Tests/ModelPreviewCoreTests",
            exclude: ["Fixtures"]),
    ])
)
