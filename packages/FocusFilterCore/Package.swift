// swift-tools-version:5.9
import PackageDescription

#if os(macOS)
let package = Package(
    name: "FocusFilterCore",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "FocusFilterCore", targets: ["FocusFilterCore"]),
        .library(name: "FocusFilterInfrastructure", targets: ["FocusFilterInfrastructure"])
    ],
    dependencies: [.package(name: "PlatformMac", path: "../PlatformMac")],
    targets: [
        .target(name: "FocusFilterCore"),
        .target(name: "FocusFilterInfrastructure", dependencies: [
            "FocusFilterCore",
            .product(name: "MacExtensionServices", package: "PlatformMac")
        ]),
        .testTarget(name: "FocusFilterCoreTests", dependencies: ["FocusFilterCore"]),
        .testTarget(name: "FocusFilterInfrastructureTests", dependencies: ["FocusFilterCore", "FocusFilterInfrastructure"])
    ]
)
#else
let package = Package(
    name: "FocusFilterCore",
    products: [.library(name: "FocusFilterCore", targets: ["FocusFilterCore"])],
    targets: [
        .target(name: "FocusFilterCore"),
        .testTarget(name: "FocusFilterCoreTests", dependencies: ["FocusFilterCore"])
    ]
)
#endif
