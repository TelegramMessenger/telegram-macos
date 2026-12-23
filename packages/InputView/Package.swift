// swift-tools-version:5.9

import PackageDescription

#if !os(macOS)
let package = Package(name: "InputView", targets: [
    .target(name: "InputView", path: "Sources/InputView/Portable"),
    .testTarget(name: "InputViewTests", dependencies: ["InputView"], path: "Tests/InputViewTests/Portable"),
])
#else
let package = Package(
    name: "InputView",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "InputView", targets: ["InputView"])],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "InputView",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "SharedCore", package: "SharedCore"),
            ],
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InputViewTests",
            dependencies: ["InputView", .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "LoomUI", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")]),
    ]
)
#endif
