// swift-tools-version:5.9
import Foundation
import PackageDescription

let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
#if os(macOS)
let portable = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portable = true
#endif
let package = Package(name: "SettingsBackend", platforms: [.macOS(.v10_13)],
    products: [.library(name: "SettingsBackend", targets: ["SettingsBackend"])],
    dependencies: (portable ? [.package(name: "TelegramEngine", path: engine)] : [
        .package(name: "TelegramCore", path: "../../../submodules/telegram-ios/submodules/TelegramCore"),
        .package(name: "SSignalKit", path: "../../../submodules/telegram-ios/submodules/SSignalKit")
    ]) + [.package(name: "PlatformServices", path: "../../PlatformServices")],
    targets: [.target(name: "SettingsBackend", dependencies: [
        .product(name: "TelegramCore", package: portable ? "TelegramEngine" : "TelegramCore"),
        .product(name: "SwiftSignalKit", package: portable ? "TelegramEngine" : "SSignalKit"),
        .product(name: "PlatformServices", package: "PlatformServices")
    ])])
