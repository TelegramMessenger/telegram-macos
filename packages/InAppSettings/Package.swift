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
    name: "InAppSettings",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "InAppSettings",
            targets: ["InAppSettings"]),
    ],
    dependencies: (portableOnly ? [.package(name: "TelegramEngine", path: engine)] : [
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit"),
        .package(name: "Postbox", path: "../../submodules/telegram-ios/submodules/Postbox"),
        .package(name: "TelegramCore", path: "../../submodules/telegram-ios/submodules/TelegramCore"),
    ]) + [
        .package(name: "SettingsBackend", path: "../TelegramCoreBackend/SettingsBackend"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(
            name: "InAppSettings",
            dependencies: [.product(name: "SettingsBackend", package: "SettingsBackend"), .product(name: "SwiftSignalKit", package: portableOnly ? "TelegramEngine" : "SSignalKit", condition: nil),
                           .product(name: "Postbox", package: portableOnly ? "TelegramEngine" : "Postbox", condition: nil),
                           .product(name: "Strings", package: "Strings", condition: nil),
                           .product(name: "PlatformServices", package: "PlatformServices"),
                           .product(name: "TelegramRust", package: "TelegramRust"),
                           .product(name: "TelegramCore", package: portableOnly ? "TelegramEngine" : "TelegramCore", condition: nil)]),
        .testTarget(name: "InAppSettingsTests", dependencies: ["InAppSettings", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SwiftSignalKit", package: portableOnly ? "TelegramEngine" : "SSignalKit"),
                                                               .product(name: "TelegramCore", package: portableOnly ? "TelegramEngine" : "TelegramCore")]),
    ]
)
