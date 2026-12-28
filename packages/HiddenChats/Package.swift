// swift-tools-version:5.5

import Foundation
import PackageDescription

let foundation: [Package.Dependency] = [
    .package(name: "BoundedInflate", path: "../BoundedInflate"),
    .package(name: "PlatformServices", path: "../PlatformServices"),
    .package(name: "TelegramRust", path: "../TelegramRust"),
]
let platformServices = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices")
let hiddenSpace: [Target] = [
    .target(
        name: "HiddenSpaceArgon2",
        path: "Sources/HiddenSpaceArgon2"),
    .target(
        name: "HiddenSpace",
        dependencies: ["HiddenSpaceArgon2", platformServices, .product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "TelegramRust", package: "TelegramRust")],
        path: "Sources/HiddenSpace"),
    .testTarget(
        name: "HiddenSpaceTests",
        dependencies: ["HiddenSpace", platformServices, .product(name: "ContentDigest", package: "BoundedInflate")],
        path: "Tests/HiddenSpaceTests"),
]

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? ""

let package: Package
if !portableOnly || !engine.isEmpty {
package = Package(
    name: "HiddenChats",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "HiddenChats", targets: ["HiddenChats"]),
        .library(name: "HiddenSpace", targets: ["HiddenSpace"]),
    ],
    dependencies: foundation + [.package(name: "SharedCore", path: "../SharedCore"), .package(name: "TelegramContext", path: "../TelegramContext")],
    targets: hiddenSpace + [
        .target(
            name: "HiddenChats",
            dependencies: [
                "HiddenSpace", platformServices, .product(name: "SharedCore", package: "SharedCore", condition: nil),
            ],
            path: "Sources/HiddenChats"),
        .testTarget(
            name: "HiddenChatsTests",
            dependencies: ["HiddenChats", "HiddenSpace", .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "SharedCore", package: "SharedCore")],
            path: "Tests/HiddenChatsTests"),
    ]
)
} else {
package = Package(
    name: "HiddenChats",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "HiddenSpace", targets: ["HiddenSpace"])],
    dependencies: foundation,
    targets: hiddenSpace
)
}
