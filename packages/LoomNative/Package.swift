// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "LoomNative",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "LoomNative", targets: ["LoomNative"])],
    dependencies: [
        .package(name: "ColorEquality", path: "../ColorEquality"),
        .package(name: "ColorPalette", path: "../ColorPalette"),
        .package(name: "IdentifiedEquatable", path: "../IdentifiedEquatable"),
        .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
        .package(name: "KeyboardKey", path: "../KeyboardKey"),
        .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "ObjcUtils", path: "../ObjcUtils"),
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit")
    ],
    targets: [
        .target(name: "LoomNative", dependencies: [
            "ColorEquality",
            "ColorPalette",
            "IdentifiedEquatable",
            "ImageDecodeXPC",
            "KeyboardKey",
            "LoomAppKit",
            "ObjcUtils",
            .product(name: "SwiftSignalKit", package: "SSignalKit")
        ])
    ]
)
