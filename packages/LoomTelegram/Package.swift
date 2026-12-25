// swift-tools-version:5.9
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
let offersAssetClient = !portableOnly
#else
let portableOnly = true
let offersAssetClient = true
#endif

var platformTestDependencies: [Target.Dependency] = [.product(name: "LoomTools", package: "Loom")]
if offersAssetClient {
platformTestDependencies += [
    .product(name: "LoomAssetClient", package: "Loom"),
    .product(name: "LoomAssetWire", package: "Loom"),
]
}
if !portableOnly {
platformTestDependencies += [.product(name: "LoomUI", package: "Loom")]
}

let windowsStack: LinkerSetting = .unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))

let sharedUITestDependencies: [Target.Dependency] = [
    "LoomTelegram",
    .product(name: "LoomCore", package: "Loom"),
    .product(name: "LoomCompiler", package: "Loom"),
    .product(name: "LoomUI", package: "Loom"),
    .product(name: "LoomTools", package: "Loom"),
]
let uiTests: Target = portableOnly
    ? .testTarget(
        name: "LoomTelegramUITests",
        dependencies: sharedUITestDependencies + [.product(name: "LoomNavigation", package: "Loom")],
        path: "Tests/LoomTelegramUITests/Portable",
        swiftSettings: [.define("LOOM_PORTABLE")],
        linkerSettings: [windowsStack])
    : .testTarget(
        name: "LoomTelegramUITests",
        dependencies: sharedUITestDependencies + [
            .product(name: "LoomGalleryDemos", package: "Loom"),
            .product(name: "LoomAudio", package: "Loom"),
            .product(name: "LoomAudioPayload", package: "Loom"),
            .product(name: "Loom2D", package: "Loom"),
            .product(name: "Loom3D", package: "Loom"),
        ],
        exclude: ["Portable/PortableTestHost.swift"])

let package = Package(
    name: "LoomTelegram",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LoomTelegram", targets: ["LoomTelegram"]),
        .library(name: "LoomDocumentTesting", targets: ["LoomDocumentTesting"]),
        .executable(name: "loom-screens", targets: ["loom-screens"]),
        .plugin(name: "LoomScreensPlugin", targets: ["LoomScreensPlugin"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(path: "../PlatformServices"),
        .package(path: "../Strings"),
    ],
    targets: [
        .target(
            name: "LoomTelegram",
            dependencies: [
                .product(name: "Colors", package: "Strings"),
                .product(name: "LoomCore", package: "Loom"),
                "PlatformServices",
            ],
            resources: [.copy("Resources/prelude.loom"), .copy("Resources/families"), .copy("Resources/prelude.md"), .copy("Resources/design.md"), .copy("Resources/skins.md"), .copy("Resources/contracts.json"), .copy("Resources/TelegramLibraries.json"), .copy("Resources/modules")]),
        .executableTarget(
            name: "loom-screens",
            dependencies: [
                "LoomTelegram",
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
            ],
            linkerSettings: [
                windowsStack,
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/Frameworks"], .when(platforms: [.macOS])),
            ]),
        .plugin(
            name: "LoomScreensPlugin",
            capability: .buildTool(),
            dependencies: ["loom-screens"]),
        .target(
            name: "LoomDocumentTesting",
            dependencies: [
                "LoomTelegram",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTools", package: "Loom"),
            ]),
        .testTarget(
            name: "LoomTelegramTests",
            dependencies: [
                "LoomTelegram",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
            ] + platformTestDependencies,
            swiftSettings: portableOnly ? [.define("LOOM_PORTABLE")] : [],
            linkerSettings: [windowsStack]),
        uiTests,
    ]
)
