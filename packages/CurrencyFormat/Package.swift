// swift-tools-version:5.5

import Foundation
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
#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
package.platforms = nil
if (ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? "").isEmpty {
    package.dependencies = []
    package.targets[0].dependencies = []
    package.targets[0].exclude += ["GramsText.swift", "Strings+CurrencyFormat.swift"]
}
}
