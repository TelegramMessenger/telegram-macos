// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("PhoneNumberUtils", "../PhoneNumberUtils"),
    ("InputDataUI", "../InputDataUI"),
]

let package = Package(
    name: "PhoneInputComponents",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PhoneInputComponents", targets: ["PhoneInputComponents"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PhoneInputComponents",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PhoneInputComponents"),
        .testTarget(
            name: "PhoneInputComponentsTests",
            dependencies: ["PhoneInputComponents", .product(name: "LoomCore", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")],
            path: "Tests/PhoneInputComponentsTests"),
    ]
)
