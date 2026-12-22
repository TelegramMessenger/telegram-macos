// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "DocumentFuzz",
    platforms: [.macOS(.v12)],
    dependencies: [
        .package(name: "DocumentXPC", path: "../../../packages/DocumentXPC"),
        .package(name: "FuzzDriver", path: "../FuzzDriver"),
    ],
    targets: [
        .executableTarget(name: "DocumentFuzz", dependencies: [
            .product(name: "DocumentXPC", package: "DocumentXPC"),
            .product(name: "DocumentServer", package: "DocumentXPC"),
            .product(name: "DocumentMessages", package: "DocumentXPC"),
            .product(name: "DocumentPreviewCore", package: "DocumentXPC"),
            .product(name: "FuzzDriver", package: "FuzzDriver"),
        ]),
    ]
)
