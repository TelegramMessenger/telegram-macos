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
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(
            name: "SwiftMath",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ],
            path: "Sources/SwiftMath",
            resources: [
                .copy("Resources/latinmodern-math.otf"),
                .copy("Resources/GUST-FONT-LICENSE.txt"),
                .copy("Resources/lppl-1-3c.txt")
            ]
        ),
        .testTarget(name: "SwiftMathTests", dependencies: ["PlatformServices", "SwiftMath"]),
    ]
)
