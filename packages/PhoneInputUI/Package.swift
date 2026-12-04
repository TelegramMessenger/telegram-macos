// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("PhoneNumberUtils", "../PhoneNumberUtils"),
    ("InputDataUI", "../InputDataUI"),
]

let package = Package(
    name: "PhoneInputUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PhoneInputUI", targets: ["PhoneInputUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PhoneInputUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PhoneInputUI"),
        .testTarget(
            name: "PhoneInputUITests",
            dependencies: ["PhoneInputUI"],
            path: "Tests/PhoneInputUITests"),
    ]
)
