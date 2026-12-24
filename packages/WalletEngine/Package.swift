// swift-tools-version:6.0

import PackageDescription

let engineBuild = Context.packageDirectory + "/../../core-xprojects/wallet-engine/build"
#if os(macOS)
let engine: Target = .binaryTarget(name: "wallet_engineFFI", path: "wallet_engineFFI.xcframework")
let engineLinks: [LinkerSetting] = [.linkedFramework("Foundation"), .linkedFramework("Security")]
#else
let engine: Target = .systemLibrary(name: "wallet_engineFFI", path: "Sources/wallet_engineFFI")
let engineLinks: [LinkerSetting] = [.unsafeFlags(["-L" + engineBuild]), .linkedLibrary("wallet_engine"), .linkedLibrary("ntdll", .when(platforms: [.windows]))]
#endif

let package = Package(
    name: "WalletEngine",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "WalletEngineFFI",
            targets: ["WalletEngineFFI"]),
    ],
    targets: [
        engine,
        .target(
            name: "WalletEngineFFI",
            dependencies: ["wallet_engineFFI"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ],
            linkerSettings: engineLinks
        ),
        .testTarget(
            name: "WalletEngineFFITests",
            dependencies: ["WalletEngineFFI"]
        ),
    ]
)
