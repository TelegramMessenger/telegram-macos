// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "SwiftMath",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SwiftMath", targets: ["SwiftMath"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        .target(
            name: "SwiftMath",
            dependencies: [.product(name: "PlatformServices", package: "PlatformServices")],
            path: "Sources/SwiftMath",
            resources: [
                .copy("Resources/latinmodern-math.otf"),
                .copy("Resources/latinmodern-math.plist")
            ]
        ),
        .testTarget(name: "SwiftMathTests", dependencies: ["PlatformServices", "SwiftMath"]),
    ]
)
