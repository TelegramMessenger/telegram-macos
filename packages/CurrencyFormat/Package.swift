// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "CurrencyFormat",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "CurrencyFormat",
            targets: ["CurrencyFormat"]),
    ],
    dependencies: [
        .package(name: "Localization", path: "../Localization"),
    ],
    targets: [
        .target(
            name: "CurrencyFormat",
            dependencies: [.product(name: "Localization", package: "Localization", condition: nil)],
            resources: [.copy("Resources/currencies.json")]),
        .testTarget(
            name: "CurrencyFormatTests",
            dependencies: ["CurrencyFormat"]),
    ]
)
#if !os(macOS)
package.platforms = nil
package.dependencies = []
package.targets[0].dependencies = []
package.targets[0].exclude += ["GramsText.swift", "Strings+CurrencyFormat.swift"]
#endif
