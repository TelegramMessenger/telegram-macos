// swift-tools-version:5.9
import PackageDescription
import Foundation

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1" && ((Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty || Context.environment["LOOM_ANDROID_HOST"] != nil)
let hasDocuments = !portableOnly
#else
let portableOnly = true
let hasDocuments = true
#endif
let speechLibrary = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../core-xprojects/speech-native/build").standardized.path
#if os(Windows)
let speechArchive = speechLibrary + "/telegram_speech.lib"
#else
let speechArchive = speechLibrary + "/libtelegram_speech.a"
#endif
let hasLibrary = !portableOnly || FileManager.default.fileExists(atPath: speechArchive)
let documentPackages: [Package.Dependency] = hasDocuments ? [.package(name: "DocumentXPC", path: "../DocumentXPC")] : []
let documentProducts: [Target.Dependency] = hasDocuments ? [.product(name: "DocumentXPC", package: "DocumentXPC")] : []
let macPackages: [Package.Dependency] = portableOnly ? [] : [
    .package(name: "PlatformMac", path: "../PlatformMac"),
]
let macProducts: [Target.Dependency] = portableOnly ? [] : [
    .product(name: "MacPixels", package: "PlatformMac", condition: .when(platforms: [.macOS])),
]
let portableProducts: [Target.Dependency] = portableOnly ? [
    .product(name: "Colors", package: "Strings"),
    .product(name: "LoomCore", package: "Loom"),
    .product(name: "LoomUI", package: "Loom"),
] : []
let macTestProducts: [Target.Dependency] = portableOnly ? [] : [
    .product(name: "MacPixels", package: "PlatformMac"),
    .product(name: "DocumentServer", package: "DocumentXPC"),
]
let macTests = ["BarcodeRecognitionTests.swift", "SubjectLiftingTests.swift", "TestBootstrap.swift"].map { "TextRecognizing/" + $0 }
let languages: Target = .target(
    name: "TranslationLanguages",
    dependencies: [
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "TelegramRust", package: "TelegramRust"),
    ])
let languagesTests: Target = .testTarget(
    name: "TranslationLanguagesTests",
    dependencies: ["TranslationLanguages", .product(name: "PlatformServices", package: "PlatformServices")])
let routing: Target = .target(name: "SpeechRoutingCore", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")])
let routingTests: Target = .testTarget(name: "SpeechRoutingCoreTests", dependencies: ["SpeechRoutingCore"])

let package = Package(
    name: "OnDeviceSpeech",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "OnDeviceSpeech", targets: ["OnDeviceSpeech"]),
        .library(name: "TranslationLanguages", targets: ["TranslationLanguages"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"), .package(name: "TelegramContext", path: "../TelegramContext"),
        .package(name: "ApiCredentials", path: "../ApiCredentials"),
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "LiveCaptions", path: "../LiveCaptions"),
        .package(name: "Loom", path: "../Loom"), .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ] + documentPackages + macPackages,
    targets: [
        languages,
        languagesTests,
        routing,
        routingTests,
        .target(name: "SpeechNative", cSettings: hasLibrary ? nil : [.define("TELEGRAM_SPEECH_MISSING")],
                linkerSettings: (hasLibrary ? [.unsafeFlags(["-L" + speechLibrary]), .linkedLibrary("telegram_speech")] : []) + [.linkedLibrary("z", .when(platforms: [.macOS, .linux, .android]))]),
        .target(
            name: "OnDeviceSpeech",
            dependencies: [
                .product(name: "LoomApp", package: "Loom"), "SpeechNative",
                "TranslationLanguages",
                "SpeechRoutingCore",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "ApiCredentials", package: "ApiCredentials"),
                .product(name: "BoundedInflate", package: "BoundedInflate", condition: .when(platforms: [.windows])),
                .product(name: "LiveCaptions", package: "LiveCaptions"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramRust", package: "TelegramRust"),
                .product(name: "PhoneNumbers", package: "Strings"),
                .product(name: "TextDetection", package: "LoomTelegramAPI"),
            ] + documentProducts + macProducts + portableProducts,
            path: "Sources/OnDeviceSpeech"),
        .testTarget(
            name: "OnDeviceSpeechTests",
            dependencies: [
                .product(name: "LoomApp", package: "Loom"), "OnDeviceSpeech", .product(name: "AccountTestSupport", package: "TelegramContext"),
                "SpeechRoutingCore", .product(name: "LiveCaptions", package: "LiveCaptions"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "NamedPipeFixtures", package: "PlatformServices"),
            ] + documentProducts + macTestProducts + portableProducts,
            path: "Tests/OnDeviceSpeechTests",
            exclude: portableOnly ? macTests : []),
    ]
)
