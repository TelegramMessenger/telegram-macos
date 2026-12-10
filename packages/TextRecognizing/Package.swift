// swift-tools-version:5.5
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "TextRecognizing",
    platforms: [.macOS(.v10_13)],
    products: [
        // Products define the executables and libraries a package produces, and make them visible to other packages.
        .library(
            name: "TextRecognizing",
            targets: ["TextRecognizing"]),
    ],
    dependencies: [
        // Dependencies declare other packages that this package depends on.
        // .package(url: /* package url */, from: "1.0.0"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "LoomNativeShimmer", path: "../LoomNativeShimmer"),
        .package(name: "Translate", path: "../Translate"),
        .package(name: "DocumentXPC", path: "../DocumentXPC"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ],
    targets: [
        // Targets are the basic building blocks of a package. A target can define a module or a test suite.
        // Targets can depend on other targets in this package, and on products in packages this package depends on.
        .target(
            name: "TextRecognizing",
            dependencies: [.product(name: "LoomCore", package: "Loom"),
                           .product(name: "LoomUI", package: "Loom"),
                           .product(name: "SharedCore", package: "SharedCore"),
                           .product(name: "LoomNativeShimmer", package: "LoomNativeShimmer"),
                           .product(name: "Translate", package: "Translate", condition: nil),
                           .product(name: "DocumentXPC", package: "DocumentXPC")]),
        .testTarget(
            name: "TextRecognizingTests",
            dependencies: [
                "TextRecognizing",
                .product(name: "DocumentServer", package: "DocumentXPC"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise", condition: nil),
            ],
            path: "Tests/TextRecognizingTests"),
    ]
)
