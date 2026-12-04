// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "LoomAppKit",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "LoomAppKit", targets: ["LoomAppKit"])],
    dependencies: [
        .package(name: "IdentifiedEquatable", path: "../IdentifiedEquatable"),
        .package(name: "KeyboardKey", path: "../KeyboardKey"),
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit")
    ],
    targets: [
        .target(name: "LoomAppKit", dependencies: [
            "IdentifiedEquatable",
            "KeyboardKey",
            .product(name: "SwiftSignalKit", package: "SSignalKit")
        ]),
        .testTarget(name: "LoomAppKitTests", dependencies: ["LoomAppKit", "KeyboardKey"])
    ]
)
