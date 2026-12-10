// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "FilePanelHooks",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "FilePanelHooks", targets: ["FilePanelHooks"])],
    dependencies: [
        .package(name: "AppAnalytics", path: "../AppAnalytics"),
    ],
    targets: [
        .target(name: "FilePanelHooks", dependencies: [
            .product(name: "AppAnalytics", package: "AppAnalytics"),
        ])
    ]
)
