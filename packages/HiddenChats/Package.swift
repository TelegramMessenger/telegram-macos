// swift-tools-version:5.5

import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? ""
let spaceOnly = portableOnly && engine.isEmpty
let core: [Target.Dependency] = portableOnly
    ? ["Postbox", "SwiftSignalKit", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") } + ["FoundationUtils"]
    : ["SharedCore"]
let corePackages: [Package.Dependency] = portableOnly
    ? [.package(name: "TelegramEngine", path: engine), .package(name: "FoundationUtils", path: "../FoundationUtils")]
    : [.package(name: "SharedCore", path: "../SharedCore")]
let chatsProducts: [Product] = [.library(name: "HiddenChats", targets: ["HiddenChats"])]
let chatsPackages: [Package.Dependency] = corePackages + [.package(name: "PlatformServices", path: "../PlatformServices")]
let chatsTargets: [Target] = [
    .target(name: "HiddenChats", dependencies: core + ["PlatformServices"]),
    .testTarget(name: "HiddenChatsTests", dependencies: core + ["HiddenChats"]),
]

let package = Package(
    name: "HiddenChats",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "HiddenSpace", targets: ["HiddenSpace"])] + (spaceOnly ? [] : chatsProducts),
    dependencies: [.package(name: "BoundedInflate", path: "../BoundedInflate")] + (spaceOnly ? [] : chatsPackages),
    targets: [
        .target(name: "HiddenSpaceArgon2"),
        .target(name: "HiddenSpace", dependencies: ["HiddenSpaceArgon2", .product(name: "ContentDigest", package: "BoundedInflate")]),
        .testTarget(name: "HiddenSpaceTests", dependencies: ["HiddenSpace", .product(name: "ContentDigest", package: "BoundedInflate")]),
    ] + (spaceOnly ? [] : chatsTargets)
)
