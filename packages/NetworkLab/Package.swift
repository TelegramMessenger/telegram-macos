// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("TelegramContext", "../TelegramContext"),
    ("PerfLab", "../PerfLab"),
]

let package = Package(
    name: "NetworkLab",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "NetworkLab", targets: ["NetworkLab"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "NetworkLab",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/NetworkLab"),
    ]
)
