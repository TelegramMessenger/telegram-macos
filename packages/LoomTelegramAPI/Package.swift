// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LoomTelegramAPI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomTelegramAPI", targets: ["LoomTelegramAPI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ],
    targets: [
        .target(
            name: "LoomTelegramAPI",
            dependencies: [.product(name: "LoomCore", package: "Loom")],
            plugins: [.plugin(name: "AppDataPlugin")]
        ),
        .plugin(name: "AppDataPlugin", capability: .buildTool()),
        .testTarget(
            name: "LoomTelegramAPITests",
            dependencies: [
                "LoomTelegramAPI",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomTools", package: "Loom"),
            ], exclude: ["Fixtures"]
        )
    ]
)
