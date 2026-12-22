// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "UniqueGiftRenderer",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "UniqueGiftRenderer", targets: ["UniqueGiftRenderer"]),
    ],
    targets: [
        .target(name: "UniqueGiftRenderer"),
        .testTarget(name: "UniqueGiftRendererTests", dependencies: ["UniqueGiftRenderer"]),
    ]
)

#if os(Linux)
package.targets.first { $0.name == "UniqueGiftRenderer" }?.exclude = [
    "UniqueGiftBackgroundCache.swift", "UniqueGiftBackgroundRenderer.swift", "UniqueGiftGlyphCache.swift",
]
package.targets.first { $0.name == "UniqueGiftRendererTests" }?.exclude = [
    "UniqueGiftBackgroundRendererTests.swift", "UniqueGiftGlyphTests.swift",
]
#endif
