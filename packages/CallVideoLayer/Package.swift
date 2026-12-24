// swift-tools-version:5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let platform = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices")

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
package = Package(
    name: "CallVideoLayer",
    products: [.library(name: "CallVideoLayer", targets: ["CallVideoLayer"])],
    dependencies: [.package(path: "../PlatformServices")],
    targets: [
        .target(name: "CallVideoLayer", dependencies: [platform], path: "Sources", exclude: [
            "Loom", "CallScreenShaders.metal", "CallWindowTransition.swift",
            "MetalCallVideoView.swift", "MetalVideoRenderView.swift", "CallVideoPictures.swift",
            "PictureCallVideo.swift", "PrivateCallVideoLayer.swift"
        ]),
        .testTarget(name: "CallVideoLayerTests", dependencies: ["CallVideoLayer", platform])
    ]
)
} else {
package = Package(
    name: "CallVideoLayer",
    platforms: [.macOS(.v10_13)],
    products: [
        // Products define the executables and libraries a package produces, and make them visible to other packages.
        .library(
            name: "CallVideoLayer",
            targets: ["CallVideoLayer"]),
    ],
    dependencies: [
        // Dependencies declare other packages that this package depends on.
        // .package(url: /* package url */, from: "1.0.0"),
        .package(path: "../PlatformServices"),
        .package(path: "../PlatformMac"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "MetalEngine", path: "../../submodules/telegram-ios/submodules/MetalEngine"),
        .package(name: "TgVoipWebrtc", path: "../../submodules/tgcalls"),
        .package(name: "TelegramCallsCore", path: "../TelegramCallsCore"),
        .package(name: "YuvConversion", path: "../../submodules/telegram-ios/submodules/YuvConversion"),
    ],
    targets: [
        // Targets are the basic building blocks of a package. A target can define a module or a test suite.
        // Targets can depend on other targets in this package, and on products in packages this package depends on.
        .target(
            name: "CallVideoLayer",
            dependencies: [platform, .product(name: "PlatformMac", package: "PlatformMac"),
                           .product(name: "LoomCore", package: "Loom"),
                           .product(name: "LoomUI", package: "Loom"),
                           .product(name: "InputDataUI", package: "InputDataUI"),
                           .product(name: "LoomAppKit", package: "LoomAppKit"),
                           .product(name: "SharedCore", package: "SharedCore"),
                           .product(name: "MetalEngine", package: "MetalEngine", condition: nil),
                           .product(name: "TgVoipWebrtc", package: "TgVoipWebrtc", condition: nil),
                           .product(name: "CallEngine", package: "TelegramCallsCore"),
                           .product(name: "YuvConversion", package: "YuvConversion", condition: nil)],
            path: "Sources/",
            exclude: ["Loom"],
            resources: [.copy("CallScreenShaders.metal")],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "CallVideoLayerTests", dependencies: ["CallVideoLayer", platform])
    ]
)
}
