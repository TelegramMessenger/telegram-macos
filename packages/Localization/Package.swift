// swift-tools-version:5.5
// The swift-tools-version declares the minimum version of Swift required to build this package.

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
    name: "Localization",
    platforms: [
        .macOS(.v10_13)
    ],
    products: [
        // Products define the executables and libraries a package produces, and make them visible to other packages.
        .library(
            name: "Localization",
            targets: ["Localization"]),
    ],
    dependencies: [
        portableOnly ? .package(name: "TelegramEngine", path: engine) : .package(name: "TelegramCore", path: "../../submodules/telegram-ios/submodules/TelegramCore"),
        .package(name: "NumberPluralization", path: "../NumberPluralization"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        // Targets are the basic building blocks of a package. A target can define a module or a test suite.
        // Targets can depend on other targets in this package, and on products in packages this package depends on.
        .target(
            name: "Localization",
            dependencies: [.product(name: "TelegramCore", package: portableOnly ? "TelegramEngine" : "TelegramCore", condition: nil),
                           .product(name: "NumberPluralization", package: "NumberPluralization", condition: nil),
                           .product(name: "Strings", package: "Strings", condition: nil),
                           .product(name: "TelegramRust", package: "TelegramRust", condition: nil),
                          ]),
        .testTarget(
            name: "LocalizationTests",
            dependencies: ["Localization"],
            path: "Tests/LocalizationTests"),
    ]
)
