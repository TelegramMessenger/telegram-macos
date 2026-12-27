// swift-tools-version:5.5

import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? ""
if portableOnly && engine.isEmpty {
    FileHandle.standardError.write(Data("TELEGRAM_ENGINE is not set: run tools/engine/stage.py <folder> and set it to the absolute path of that folder\n".utf8))
    exit(1)
}

let package = Package(
    name: "TelegramMediaResources",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "TelegramMediaResources",
            targets: ["TelegramMediaResources"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Strings", path: "../Strings"),
    ] + (portableOnly ? [.package(name: "TelegramEngine", path: engine)] : [
        .package(name: "Postbox", path: "../../submodules/telegram-ios/submodules/Postbox"),
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit"),
        .package(name: "TelegramCore", path: "../../submodules/telegram-ios/submodules/TelegramCore")
    ]),
    targets: [
        .target(
            name: "TelegramMediaResources",
            dependencies: [
                .product(name: "Strings", package: "Strings"), .product(name: "Colors", package: "Strings"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "Postbox", package: portableOnly ? "TelegramEngine" : "Postbox", condition: nil),
                .product(name: "SwiftSignalKit", package: portableOnly ? "TelegramEngine" : "SSignalKit", condition: nil),
                .product(name: "TelegramCore", package: portableOnly ? "TelegramEngine" : "TelegramCore", condition: nil)
            ]),
        .testTarget(
            name: "TelegramMediaResourcesTests",
            dependencies: [
                "TelegramMediaResources",
                .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "PlatformTestSupport", package: "PlatformServices", condition: .when(platforms: [.linux])),
                .product(name: "Postbox", package: portableOnly ? "TelegramEngine" : "Postbox"),
                .product(name: "SwiftSignalKit", package: portableOnly ? "TelegramEngine" : "SSignalKit"),
                .product(name: "TelegramCore", package: portableOnly ? "TelegramEngine" : "TelegramCore"),
                .product(name: "Colors", package: "Strings"),
            ]),
    ]
)
