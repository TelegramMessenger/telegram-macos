// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
]

let package = Package(
    name: "ModelPreviewUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ModelPreviewUI", targets: ["ModelPreviewUI", "ModelPreviewCore"]),
        .library(name: "ModelPreviewImport", targets: ["ModelPreviewImport"]),
    ],
    dependencies: deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "ModelPreviewCore",
            dependencies: [],
            path: "Sources/ModelPreviewCore",
            linkerSettings: [
                .linkedFramework("SceneKit"),
            ]),
        .target(
            name: "ModelPreviewImport",
            dependencies: ["ModelPreviewCore"],
            path: "Sources/ModelPreviewImport",
            linkerSettings: [
                .linkedFramework("SceneKit"),
                .linkedFramework("ModelIO"),
            ]),
        .target(
            name: "ModelPreviewUI",
            dependencies: ["ModelPreviewCore"] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ModelPreviewUI"),
        .testTarget(
            name: "ModelPreviewUITests",
            dependencies: ["ModelPreviewCore", "ModelPreviewUI"],
            path: "Tests/ModelPreviewUITests"),
        .testTarget(
            name: "ModelPreviewCoreTests",
            dependencies: ["ModelPreviewCore", "ModelPreviewImport"],
            path: "Tests/ModelPreviewCoreTests"),
    ]
)
