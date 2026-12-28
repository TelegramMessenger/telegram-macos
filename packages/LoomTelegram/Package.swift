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
let rustLibrary = Context.environment["LOOM_RUST_LIBRARY"] ?? Context.packageDirectory + "/../../rust/app/build"
let toolLink: [LinkerSetting] = portableOnly ? [
    .unsafeFlags(["-L", rustLibrary]), .linkedLibrary("loom_bridge"),
] + ["ntdll", "userenv", "ws2_32", "dbghelp"].map { .linkedLibrary($0, .when(platforms: [.windows])) } : []

let compilerDependencies: [Target.Dependency] = [
    "LoomTelegram",
    .product(name: "LoomCore", package: "Loom"),
    .product(name: "LoomCompiler", package: "Loom"),
]
let sharedUITestDependencies = compilerDependencies + [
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
            .product(name: "LoomCoreAnimation", package: "Loom"),
            .product(name: "LoomGeometry", package: "Loom"),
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
        .executable(name: "loom-screens", targets: ["loom-screens"]),
        .plugin(name: "LoomScreensPlugin", targets: ["LoomScreensPlugin"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(path: "../NumberPluralization"),
        .package(path: "../PlatformServices"),
        .package(path: "../Strings"),
        .package(path: "../TelegramRust"),
    ],
    targets: [
        .target(
            name: "LoomTelegram",
            dependencies: [
                .product(name: "Colors", package: "Strings"),
                .product(name: "LoomCore", package: "Loom"),
                "NumberPluralization",
                "PlatformServices",
                "TelegramRust",
            ],
            resources: [.copy("Resources/prelude.loom"), .copy("Resources/families"), .copy("Resources/prelude.md"), .copy("Resources/design.md"), .copy("Resources/skins.md"), .copy("Resources/contracts.json"), .copy("Resources/TelegramLibraries.json"), .copy("Resources/modules")]),
        .executableTarget(
            name: "loom-screens",
            dependencies: compilerDependencies + [.product(name: "TelegramRust", package: "TelegramRust")],
            linkerSettings: [
                windowsStack,
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/Frameworks", "-Xlinker", "-rpath", "-Xlinker", rustLibrary], .when(platforms: [.macOS])),
            ] + toolLink),
        .plugin(
            name: "LoomScreensPlugin",
            capability: .buildTool(),
            dependencies: ["loom-screens"]),
        .testTarget(
            name: "LoomTelegramTests",
            dependencies: compilerDependencies + platformTestDependencies,
            swiftSettings: portableOnly ? [.define("LOOM_PORTABLE")] : [],
            linkerSettings: [windowsStack]),
        uiTests,
    ]
)
