// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "UniqueGiftRenderer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "UniqueGiftRenderer", targets: ["UniqueGiftRenderer"]),
    ],
    targets: [
        .target(name: "UniqueGiftRenderer", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .testTarget(name: "UniqueGiftRendererTests", dependencies: ["UniqueGiftRenderer"]),
    ]
)

#if !os(macOS)
package.targets.first { $0.name == "UniqueGiftRendererTests" }?.exclude = [
    "UniqueGiftCoreAnimationReferenceTests.swift",
]
#endif
