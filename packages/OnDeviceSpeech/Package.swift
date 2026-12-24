// swift-tools-version:5.9
import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let speechLibrary = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../core-xprojects/speech-native/build").standardized.path
let languages: Target = .target(
    name: "TranslationLanguages",
    dependencies: [
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "PlatformServices", package: "PlatformServices"),
    ])
let languagesTests: Target = .testTarget(
    name: "TranslationLanguagesTests",
    dependencies: ["TranslationLanguages", .product(name: "PlatformServices", package: "PlatformServices")])

let package = Package(
    name: "OnDeviceSpeech",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "OnDeviceSpeech", targets: ["OnDeviceSpeech"]),
        .library(name: "TranslationLanguages", targets: ["TranslationLanguages"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "ApiCredentials", path: "../ApiCredentials"),
        .package(name: "LiveCaptions", path: "../LiveCaptions"),
        .package(name: "DocumentXPC", path: "../DocumentXPC"), 
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ],
    targets: [
        languages,
        languagesTests,
        .target(name: "SpeechNative", linkerSettings: [.unsafeFlags(["-L" + speechLibrary]), .linkedLibrary("telegram_speech"), .linkedLibrary("z")]),
        .target(
            name: "OnDeviceSpeech",
            dependencies: [
                "SpeechNative",
                "TranslationLanguages",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "LiveCaptions", package: "LiveCaptions"),
                .product(name: "DocumentXPC", package: "DocumentXPC", condition: .when(platforms: [.macOS])),
                .product(name: "MacPixels", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/OnDeviceSpeech"),
        .testTarget(
            name: "OnDeviceSpeechTests",
            dependencies: [
                "OnDeviceSpeech",
                .product(name: "DocumentXPC", package: "DocumentXPC"),
                .product(name: "DocumentServer", package: "DocumentXPC"),
                .product(name: "SharedCore", package: "SharedCore"), 
            ],
            path: "Tests/OnDeviceSpeechTests"),
    ]
)
if portableOnly {
    package.products = [.library(name: "TranslationLanguages", targets: ["TranslationLanguages"])]
    package.dependencies = [.package(name: "SharedCore", path: "../SharedCore"), .package(name: "PlatformServices", path: "../PlatformServices")]
    package.targets = [languages, languagesTests]
}
