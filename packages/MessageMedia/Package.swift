// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "MessageMedia",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MessageMedia", targets: ["MessageMedia"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
    ],
    targets: [
        .target(name: "MessageMedia", dependencies: [
            .product(name: "SharedCore", package: "SharedCore"),
        ]),
    ]
)
