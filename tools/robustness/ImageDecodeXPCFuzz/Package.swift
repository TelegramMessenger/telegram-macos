// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "ImageDecodeFuzz",
    platforms: [.macOS(.v12)],
    dependencies: [
        .package(name: "ImageDecodeXPC", path: "../../../packages/ImageDecodeXPC"),
        .package(name: "FuzzDriver", path: "../FuzzDriver"),
    ],
    targets: [
        .executableTarget(name: "ImageDecodeFuzz", dependencies: [
            .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"),
            .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
            .product(name: "FuzzDriver", package: "FuzzDriver"),
        ]),
    ]
)
