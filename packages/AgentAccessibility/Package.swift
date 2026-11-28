// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "AgentAccessibility",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AgentAccessibility", targets: ["AgentAccessibility"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "AgentAccessibility",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/AgentAccessibility"),
        .testTarget(
            name: "AgentAccessibilityTests",
            dependencies: ["AgentAccessibility"],
            path: "Tests/AgentAccessibilityTests"),
    ]
)
