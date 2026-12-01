// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "CrashReports",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CrashReports", targets: ["CrashReports"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(
            name: "CrashReports",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/CrashReports"),
        .testTarget(
            name: "CrashReportsTests",
            dependencies: ["CrashReports"],
            path: "Tests/CrashReportsTests"),
    ]
)
