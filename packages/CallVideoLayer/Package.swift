// swift-tools-version:5.9

import PackageDescription
import Foundation

let platform = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices")
let videoCoreTargets: [Target] = [
    .target(name: "CallVideoCore", dependencies: [platform]),
    .testTarget(name: "CallVideoCoreTests", dependencies: ["CallVideoCore", platform]),
]

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
let onMac = true
#else
let portableOnly = true
let onMac = false
#endif

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? ""
let hasPictures = !engine.isEmpty && FileManager.default.fileExists(atPath: here.appendingPathComponent("../Loom/Package.swift").standardized.path)
let pictureDependencies: [Target.Dependency] = [
    "CallVideoCore", .product(name: "LoomCore", package: "Loom"), .product(name: "CallParts", package: "CallsMediaIsolation"),
    .product(name: "SwiftSignalKit", package: "TelegramEngine"),
]
let pictureTargets: [Target] = [
    .target(name: "CallPictures", dependencies: pictureDependencies),
    .testTarget(name: "CallPicturesTests", dependencies: ["CallPictures"] + pictureDependencies),
]

let hasLayer = hasPictures && !onMac
let layerDependencies: [Target.Dependency] = pictureDependencies + [
    "CallPictures", platform, .product(name: "FoundationUtils", package: "FoundationUtils"),
    .product(name: "LoomUI", package: "Loom"), .product(name: "LoomNavigation", package: "Loom"), .product(name: "LoomSignalBridge", package: "SharedCore"),
    .product(name: "InputDataUI", package: "InputDataUI"),
]
let layerTargets: [Target] = [
    .target(name: "CallVideoLayer", dependencies: layerDependencies, path: "Sources/",
            exclude: ["Loom", "CallVideoCore", "CallPictures", "CallVideoPictures.swift", "MetalCallVideoView.swift", "MetalVideoRenderView.swift",
                      "PrivateCallVideoLayer.swift", "CallScreenShaders.metal"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    .testTarget(name: "CallVideoLayerTests", dependencies: ["CallVideoLayer"] + layerDependencies),
]

let package: Package
if portableOnly {
var dependencies: [Package.Dependency] = [.package(path: "../PlatformServices")]
if hasPictures {
    dependencies += [.package(name: "Loom", path: "../Loom"), .package(name: "CallsMediaIsolation", path: "../CallsMediaIsolation"), .package(name: "TelegramEngine", path: engine)]
}
if hasLayer {
    dependencies += [.package(name: "FoundationUtils", path: "../FoundationUtils"), .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "SharedCore", path: "../SharedCore"), .package(name: "InputDataUI", path: "../InputDataUI")]
}
package = Package(
    name: "CallVideoLayer",
    products: [.library(name: "CallVideoCore", targets: ["CallVideoCore"])] + (hasPictures ? [.library(name: "CallPictures", targets: ["CallPictures"])] : [])
        + (hasLayer ? [.library(name: "CallVideoLayer", targets: ["CallVideoLayer"])] : []),
    dependencies: dependencies,
    targets: videoCoreTargets + (hasPictures ? pictureTargets : []) + (hasLayer ? layerTargets : [])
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
    targets: videoCoreTargets + [
        .target(
            name: "CallVideoLayer",
            dependencies: ["CallVideoCore", platform, .product(name: "PlatformMac", package: "PlatformMac"),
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
            exclude: ["Loom", "CallVideoCore", "CallPictures", "Portable"],
            resources: [.copy("CallScreenShaders.metal")],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ]
)
}
