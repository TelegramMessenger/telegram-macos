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
        .package(path: "../BoundedInflate"),
        .package(path: "../LoomStore"),
        .package(path: "../LoomTelegram"),
        .package(path: "../LoomCompilerXPC"),
    ],
    targets: [
        .executableTarget(
            name: "loomc-telegram",
            dependencies: [
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomDeveloperClient", package: "LoomStore"),
                .product(name: "LoomCommandLine", package: "Loom", condition: .when(platforms: [.macOS])),
                .product(name: "LoomTools", package: "Loom", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
                .product(name: "LoomCompilerCore", package: "LoomCompilerXPC"),
            ]),
    ]
)
