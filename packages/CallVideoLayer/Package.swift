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

let onMac = TargetDependencyCondition.when(platforms: [.macOS])
let offMac = TargetDependencyCondition.when(platforms: [.linux, .windows])

var package = Package(
    name: "CallVideoLayer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CallVideoLayer", targets: ["CallVideoLayer"]),
        .library(name: "CallVideoCore", targets: ["CallVideoCore"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "InputDataUI", path: "../InputDataUI"),
        .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "MetalEngine", path: "../../submodules/telegram-ios/submodules/MetalEngine"),
        .package(name: "TgVoipWebrtc", path: "../../submodules/tgcalls"),
        .package(name: "TelegramCallsCore", path: "../TelegramCallsCore"),
        .package(name: "CallsMediaIsolation", path: "../CallsMediaIsolation"),
        .package(name: "FoundationUtils", path: "../FoundationUtils"),
        .package(name: "YuvConversion", path: "../../submodules/telegram-ios/submodules/YuvConversion"),
    ],
    targets: videoCoreTargets + [
        .target(
            name: "CallVideoLayer",
            dependencies: ["CallVideoCore", platform, .product(name: "PlatformMac", package: "PlatformMac", condition: onMac),
                           .product(name: "LoomCore", package: "Loom"),
                           .product(name: "LoomUI", package: "Loom"),
                           .product(name: "LoomNavigation", package: "Loom", condition: offMac),
                           .product(name: "InputDataUI", package: "InputDataUI"),
                           .product(name: "LoomAppKit", package: "LoomAppKit", condition: onMac),
                           .product(name: "SharedCore", package: "SharedCore"),
                           .product(name: "FoundationUtils", package: "FoundationUtils", condition: offMac),
                           .product(name: "CallParts", package: "CallsMediaIsolation", condition: offMac),
                           .product(name: "MetalEngine", package: "MetalEngine", condition: onMac),
                           .product(name: "TgVoipWebrtc", package: "TgVoipWebrtc", condition: onMac),
                           .product(name: "CallEngine", package: "TelegramCallsCore", condition: onMac),
                           .product(name: "YuvConversion", package: "YuvConversion", condition: onMac)],
            path: "Sources/",
            exclude: ["Loom", "CallVideoCore"],
            resources: [.copy("CallScreenShaders.metal")],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ]
)

if portableOnly {
    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
    if engine.isEmpty || !FileManager.default.fileExists(atPath: here.appendingPathComponent("../Loom/Package.swift").standardized.path) {
        package = Package(name: "CallVideoLayer", products: [.library(name: "CallVideoCore", targets: ["CallVideoCore"])],
                          dependencies: [.package(name: "PlatformServices", path: "../PlatformServices")], targets: videoCoreTargets)
    } else {
        let native = ["PlatformMac", "LoomAppKit", "MetalEngine", "TgVoipWebrtc", "TelegramCallsCore", "YuvConversion"]
        let added: [Target.Dependency] = [.product(name: "LoomSignalBridge", package: "SharedCore"), .product(name: "SwiftSignalKit", package: "TelegramEngine")]
        package.dependencies.removeAll { native.contains($0.name ?? "") }
        package.dependencies.append(.package(name: "TelegramEngine", path: engine))
        let layer = package.targets.first { $0.name == "CallVideoLayer" }!
        layer.dependencies = layer.dependencies.filter {
            if case let .productItem(_, owner, _, _) = $0 { return !native.contains(owner ?? "") }
            return true
        } + added
        package.targets.append(.testTarget(name: "CallVideoLayerTests", dependencies: ["CallVideoLayer"] + layer.dependencies))
    }
}
