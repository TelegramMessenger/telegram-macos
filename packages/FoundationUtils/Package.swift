// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "FoundationUtils",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "FoundationUtils",
            targets: ["FoundationUtils"]),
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
        .testTarget(
            name: "FoundationUtilsTests",
            dependencies: ["FoundationUtils"],
            path: "Tests/FoundationUtilsTests"),
    ]
)
