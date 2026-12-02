// swift-tools-version: 5.9
import PackageDescription

let fixtures: [String] = []
let fixtureDependencies: [Target.Dependency] = [
    "Localization", "TelegramCore", "LoomTelegram", .product(name: "LoomCore", package: "Loom"),
    .product(name: "LoomUI", package: "Loom"), .product(name: "SwiftSignalKit", package: "SSignalKit"),
]

let package = Package(
    name: "ScreenEquivalence",
    platforms: [.macOS(.v10_13)],
    dependencies: [
        .package(path: "../packages/Loom"),
        .package(path: "../packages/LoomTelegram"),
        .package(path: "../packages/Strings"),
        .package(path: "../packages/NumberPluralization"),
        .package(path: "../SSignalKit"),
    ],
    targets: [
        .target(name: "TelegramCore"),
        .target(name: "Localization", dependencies: [
            "TelegramCore", "Strings", "NumberPluralization", .product(name: "SwiftSignalKit", package: "SSignalKit"),
        ]),
        .executableTarget(name: "snapshot", dependencies: fixtures.map { .target(name: $0) } + [
            "Localization", "TelegramCore", "LoomTelegram",
            .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
        ]),
    ] + fixtures.map { .target(name: $0, dependencies: fixtureDependencies) }
)
