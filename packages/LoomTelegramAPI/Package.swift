// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LoomTelegramAPI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomTelegramAPI", targets: ["LoomTelegramAPI"]),
        .library(name: "TextDetection", targets: ["TextDetection"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(
            name: "LoomTelegramAPI",
            dependencies: [.product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), "TelegramRust"],
            plugins: [.plugin(name: "AppDataPlugin")]
        ),
        .plugin(name: "AppDataPlugin", capability: .buildTool()),
        .target(name: "TextDetection", dependencies: [.product(name: "LoomCore", package: "Loom", condition: .when(platforms: [.linux, .windows, .android]))]),
        .testTarget(name: "TextDetectionTests", dependencies: ["TextDetection", "TelegramRust"]),
        .testTarget(
            name: "LoomTelegramAPITests",
            dependencies: [
                "LoomTelegramAPI",
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ], exclude: ["Fixtures"]
        )
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
package.platforms = nil
}
