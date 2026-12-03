// swift-tools-version:5.5
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "TGUIKit",
    platforms: [.macOS(.v10_13)],
    products: [
        // Products define the executables and libraries a package produces, and make them visible to other packages.
        .library(
            name: "TGUIKit",
            targets: ["TGUIKit"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomNative", path: "../LoomNative"),
        .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
        // Dependencies declare other packages that this package depends on.
        // .package(url: /* package url */, from: "1.0.0"),
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit"),
        .package(name: "ColorPalette", path: "../ColorPalette"),
        .package(name: "ObjcUtils", path: "../ObjcUtils"),
        
    ],
    targets: [
        .target(
            name: "TGUIKit",
            dependencies: [.product(name: "LoomNavigation", package: "Loom"), .product(name: "LoomNative", package: "LoomNative"), .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "SwiftSignalKit", package: "SSignalKit", condition: nil),
                           .product(name: "ColorPalette", package: "ColorPalette", condition: nil),
                          ],
            path: "Sources"),
        .testTarget(
            name: "TGUIKitTests",
            dependencies: ["TGUIKit", .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "LoomNavigation", package: "Loom"), .product(name: "LoomNative", package: "LoomNative"), .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"), .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"), .product(name: "ObjcUtils", package: "ObjcUtils"), .product(name: "ColorPalette", package: "ColorPalette")],
            path: "Tests/TGUIKitTests"),
    ]
)
