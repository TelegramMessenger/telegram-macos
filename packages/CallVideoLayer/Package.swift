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
#else
let portableOnly = true
#endif

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? ""
let hasPictures = !engine.isEmpty && ["../Loom/Package.swift", "../../submodules/tgcalls/tgcalls/Instance.h"].allSatisfy {
    FileManager.default.fileExists(atPath: here.appendingPathComponent($0).standardized.path)
}
let pictureDependencies: [Target.Dependency] = [
    "CallVideoCore", .product(name: "LoomCore", package: "Loom"), .product(name: "CallEngine", package: "TelegramCallsCore"),
    portableOnly ? .product(name: "SwiftSignalKit", package: "TelegramEngine") : .product(name: "SharedCore", package: "SharedCore"),
]
let pictureTargets: [Target] = [
    .target(name: "CallPictures", dependencies: pictureDependencies),
    .testTarget(name: "CallPicturesTests", dependencies: ["CallPictures"] + pictureDependencies),
]

let package: Package
if portableOnly {
package = Package(
    name: "CallVideoLayer",
    products: [.library(name: "CallVideoCore", targets: ["CallVideoCore"])] + (hasPictures ? [.library(name: "CallPictures", targets: ["CallPictures"])] : []),
    dependencies: [.package(path: "../PlatformServices")]
        + (hasPictures ? [.package(name: "Loom", path: "../Loom"), .package(name: "TelegramCallsCore", path: "../TelegramCallsCore"), .package(name: "TelegramEngine", path: engine)] : []),
    targets: videoCoreTargets + (hasPictures ? pictureTargets : [])
)
} else {
package = Package(
    name: "CallVideoLayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CallVideoLayer", targets: ["CallVideoLayer"]),
        .library(name: "CallVideoCore", targets: ["CallVideoCore"]),
        .library(name: "CallPictures", targets: ["CallPictures"]),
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
    targets: videoCoreTargets + pictureTargets + [
        .target(
            name: "CallVideoLayer",
            dependencies: ["CallVideoCore", "CallPictures", platform, .product(name: "PlatformMac", package: "PlatformMac"),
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
            exclude: ["Loom", "CallVideoCore", "CallPictures"],
            resources: [.copy("CallScreenShaders.metal")],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ]
)
}
