// swift-tools-version:6.0

import Foundation
import PackageDescription

let engineBuild = Context.packageDirectory + "/../../core-xprojects/wallet-engine/build"
#if os(macOS)
let engine: Target = .binaryTarget(name: "wallet_engineFFI", path: "wallet_engineFFI.xcframework")
let engineLinks: [LinkerSetting] = [.linkedFramework("Foundation"), .linkedFramework("Security")]
#else
let engineLibraries = ["libwallet_engine.a", "wallet_engine.lib"].map { engineBuild + "/" + $0 }
let engineBindings = Context.packageDirectory + "/Sources/WalletEngineFFI/WalletEngineFFI.swift"
if !engineLibraries.contains(where: FileManager.default.fileExists(atPath:)) || !FileManager.default.fileExists(atPath: engineBindings) {
    FileHandle.standardError.write(Data("The wallet engine library is not built: run bash core-xprojects/wallet-engine/wallet-engine/build.sh submodules/telegram-ios/third-party/wallet-engine/wallet-engine core-xprojects/wallet-engine/build packages/WalletEngine in the repository root\n".utf8))
    exit(1)
}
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
