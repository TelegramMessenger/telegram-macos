// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LoomTelegramAPI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomTelegramAPI", targets: ["LoomTelegramAPI"]),
        .library(name: "LoomTelegramLab", targets: ["LoomTelegramLab"]),
        .executable(name: "loom-telegram-lab", targets: ["LoomTelegramLabCLI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "LoomStore", path: "../LoomStore"),
    ],
    targets: [
        .target(
            name: "LoomTelegramAPI",
            dependencies: [.product(name: "LoomCore", package: "Loom")]
        ),
        .target(
            name: "LoomTelegramLab",
            dependencies: [
                "LoomTelegramAPI",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomStore", package: "LoomStore"),
            ],
            exclude: ["Gallery/demo.telegram.libraries.json", "Gallery/demo.telegram.mock.json", "Gallery/demo.telegram.test.loom"],
            resources: [
                .copy("Gallery/demo.telegram.loom"),
                .copy("Gallery/Pages"),
            ]
        ),
        .executableTarget(
            name: "LoomTelegramLabCLI",
            dependencies: ["LoomTelegramLab"]
        ),
        .testTarget(
            name: "LoomTelegramAPITests",
            dependencies: [
                "LoomTelegramAPI",
                "LoomTelegramLab",
                .product(name: "LoomBenchSupport", package: "Loom"),
                .product(name: "LoomGalleryDemos", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTools", package: "Loom"),
                .product(name: "LoomStore", package: "LoomStore"),
            ]
        )
    ]
)
