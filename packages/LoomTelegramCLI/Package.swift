// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LoomTelegramCLI",
    platforms: [.macOS(.v10_13)],
    products: [
        .executable(name: "loomc-telegram", targets: ["loomc-telegram"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(path: "../LoomDeveloperBridge"),
        .package(path: "../LoomTelegram"),
    ],
    targets: [
        .executableTarget(
            name: "loomc-telegram",
            dependencies: [
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomDeveloperClient", package: "LoomDeveloperBridge"),
                .product(name: "LoomCommandLine", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
            ]),
    ]
)
