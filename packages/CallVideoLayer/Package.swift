// swift-tools-version:5.9

import PackageDescription

let platform = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices")

let callVideoCoreTargets: [Target] = [
    .target(name: "CallVideoCore", dependencies: [platform], path: "Sources/CallVideoCore"),
    .testTarget(name: "CallVideoCoreTests", dependencies: ["CallVideoCore", platform]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let package: Package
if portableOnly {
package = Package(
    name: "CallVideoLayer",
    products: [.library(name: "CallVideoCore", targets: ["CallVideoCore"])],
    dependencies: [.package(path: "../PlatformServices")],
    targets: callVideoCoreTargets
)
} else {
package = Package(
    name: "CallVideoLayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CallVideoLayer", targets: ["CallVideoLayer"]),
        .library(name: "CallVideoCore", targets: ["CallVideoCore"]),
    ],
    dependencies: [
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
    targets: callVideoCoreTargets + [
        .target(
            name: "CallVideoLayer",
            dependencies: [
                "CallVideoCore",
                platform,
                .product(name: "PlatformMac", package: "PlatformMac"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomAppKit", package: "LoomAppKit"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "MetalEngine", package: "MetalEngine", condition: nil),
                .product(name: "TgVoipWebrtc", package: "TgVoipWebrtc", condition: nil),
                .product(name: "CallEngine", package: "TelegramCallsCore"),
                .product(name: "YuvConversion", package: "YuvConversion", condition: nil),
            ],
            path: "Sources/",
            exclude: ["Loom", "CallVideoCore"],
            resources: [.copy("CallScreenShaders.metal")],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ]
)
}
