// swift-tools-version:5.5

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? ""

let package = Package(
    name: "FoundationUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "FoundationUtils", targets: ["FoundationUtils"]),
        .library(name: "FastBlur", targets: ["FastBlur"]),
    ],
    dependencies: [
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit"),
    ],
    targets: [
        .target(name: "FoundationUtils", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")]),
        .target(name: "FastBlur", cSettings: [.unsafeFlags(["-O2"], .when(configuration: .release))]),
        .testTarget(name: "FoundationUtilsTests", dependencies: ["FoundationUtils"]),
        .testTarget(name: "FastBlurTests", dependencies: ["FastBlur"]),
    ]
)

if portableOnly {
    package.dependencies = engine.isEmpty ? [] : [.package(name: "TelegramEngine", path: engine)]
    package.targets[0].dependencies = engine.isEmpty ? [] : [.product(name: "SwiftSignalKit", package: "TelegramEngine")]
    package.targets[0].exclude = engine.isEmpty ? ["FileDownloadSignal.swift", "ResourcesQueue.swift"] : []
}
