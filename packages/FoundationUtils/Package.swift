// swift-tools-version:5.5

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? ""

let package: Package
if portableOnly {
package = Package(
    name: "FoundationUtils",
    products: [.library(name: "FoundationUtils", targets: ["FoundationUtils"])],
    dependencies: engine.isEmpty ? [] : [.package(name: "TelegramEngine", path: engine)],
    targets: [
        .target(
            name: "FoundationUtils",
            dependencies: engine.isEmpty ? [] : [.product(name: "SwiftSignalKit", package: "TelegramEngine")],
            exclude: engine.isEmpty ? ["FileDownloadSignal.swift", "ResourcesQueue.swift"] : []),
        .testTarget(name: "FoundationUtilsTests", dependencies: ["FoundationUtils"]),
    ]
)
} else {
package = Package(
    name: "FoundationUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "FoundationUtils",
            targets: ["FoundationUtils"]),
        .library(
            name: "ObjcUtils",
            targets: ["ObjcUtils"]),
    ],
    dependencies: [
        .package(name: "SSignalKit", path: "../../submodules/telegram-ios/submodules/SSignalKit"),
    ],
    targets: [
        .target(
            name: "FoundationUtils",
            dependencies: [
                .product(name: "SwiftSignalKit", package: "SSignalKit", condition: nil),
            ]),
        .target(
            name: "ObjcUtils",
            dependencies: [],
            path: "Sources/ObjcUtils",
            publicHeadersPath: ".",
            cSettings: [.unsafeFlags(["-O2"], .when(configuration: .release))],
            linkerSettings: [.linkedLibrary("z")]),
        .testTarget(
            name: "FoundationUtilsTests",
            dependencies: ["FoundationUtils"],
            path: "Tests/FoundationUtilsTests"),
        .testTarget(
            name: "ObjcUtilsTests",
            dependencies: ["ObjcUtils"],
            path: "Tests/ObjcUtilsTests",
            resources: [.copy("Fixtures")]),
    ]
)
}
