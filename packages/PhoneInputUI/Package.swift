// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("PhoneNumberUtils", "../PhoneNumberUtils"),
    ("TelegramTheme", "../TelegramTheme"),
]

let package = Package(
    name: "PhoneInputUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PhoneInputUI", targets: ["PhoneInputUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "PhoneInputUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/PhoneInputUI"),
    ]
)
