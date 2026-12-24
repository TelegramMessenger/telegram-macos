// swift-tools-version:5.5

import Foundation
import PackageDescription

let contentDigest = Package.Dependency.package(name: "BoundedInflate", path: "../BoundedInflate")
let hiddenSpace: [Target] = [
    .target(
        name: "HiddenSpaceArgon2",
        path: "Sources/HiddenSpaceArgon2",
        exclude: ["LICENSE"],
        cSettings: [
            .define("ARGON2_NO_THREADS"),
            .headerSearchPath("."),
        ]),
    .target(
        name: "HiddenSpace",
        dependencies: ["HiddenSpaceArgon2", .product(name: "ContentDigest", package: "BoundedInflate")],
        path: "Sources/HiddenSpace"),
    .testTarget(
        name: "HiddenSpaceTests",
        dependencies: ["HiddenSpace", .product(name: "ContentDigest", package: "BoundedInflate")],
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
    dependencies: [
        contentDigest, .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: hiddenSpace + [
        .target(
            name: "HiddenChats",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore", condition: nil),
            ],
            path: "Sources/HiddenChats"),
        .testTarget(
            name: "HiddenChatsTests",
            dependencies: ["HiddenChats"],
            path: "Tests/HiddenChatsTests"),
    ]
)
} else {
package = Package(
    name: "HiddenChats",
    products: [.library(name: "HiddenSpace", targets: ["HiddenSpace"])],
    dependencies: [contentDigest],
    targets: hiddenSpace
)
}
