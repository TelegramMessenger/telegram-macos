// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
let package = Package(
    name: "ImgLab",
    platforms: [.macOS(.v10_13)],
    dependencies: [
        .package(name: "ImageDecodeXPC", path: root + "/packages/ImageDecodeXPC"),
        .package(name: "libwebp", path: root + "/submodules/libwebp"),
        .package(name: "Svg", path: root + "/packages/Svg"),
        .package(name: "SSignalKit", path: root + "/submodules/telegram-ios/submodules/SSignalKit"),
    ],
    targets: [
        .executableTarget(name: "Service", dependencies: [.product(name: "ImageDecodeServer", package: "ImageDecodeXPC")]),
        .testTarget(name: "ProductionAdapterTests", dependencies: ["ProductionAdapter", .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"), .product(name: "SwiftSignalKit", package: "SSignalKit")]),
        .target(name: "ProductionAdapter", dependencies: [.product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"), .product(name: "SwiftSignalKit", package: "SSignalKit")]),
        .executableTarget(name: "Host", dependencies: [
            "ProductionAdapter",
            .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"),
            .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
            .product(name: "libwebp", package: "libwebp"),
            .product(name: "Svg", package: "Svg"),
            .product(name: "SwiftSignalKit", package: "SSignalKit"),
        ]),
    ]
)
