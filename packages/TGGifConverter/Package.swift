// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "TGGifConverter",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TGGifConverter", targets: ["TGGifConverter"]),
        .library(name: "TGGifConverterXPC", targets: ["TGGifConverterXPC"]),
    ],
    dependencies: [
        .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(name: "TGGifConverter", path: "Sources/TGGifConverter", publicHeadersPath: ".", linkerSettings: [.linkedFramework("AVFoundation"), .linkedFramework("CoreMedia"), .linkedFramework("CoreVideo")]),
        .target(name: "TGGifConverterXPC", dependencies: ["TGGifConverter", .product(name: "SharedCore", package: "SharedCore")]),
        .testTarget(name: "TGGifConverterTests", dependencies: ["TGGifConverter", "TGGifConverterXPC", .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"), .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC")]),
    ]
)
