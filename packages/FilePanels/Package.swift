// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "FilePanels",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "FilePanels", targets: ["FilePanels"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "TelegramTheme", path: "../TelegramTheme"),
    ],
    targets: [
        .target(
            name: "FilePanels",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil),
            ],
            path: "Sources/FilePanels"),
    ]
)
