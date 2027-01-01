// swift-tools-version:5.9
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

let androidMedia = Context.environment["TELEGRAM_ANDROID_MEDIA_NATIVE"].flatMap { $0.isEmpty ? nil : $0 }
let tlottieLibrary = root.appendingPathComponent("core-xprojects/tlottie/build").path
let tlottieHeaders = root.appendingPathComponent("submodules/tlottie/include").path

let package = Package(
    name: "TelegramXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AudioDecodeCore", targets: ["AudioDecodeCore"]),
        .library(name: "AudioDecodeHelperCore", targets: ["AudioDecodeHelperCore"]),
        .library(name: "AudioDecodeXPC", targets: ["AudioDecodeXPC"]),
        .library(name: "AudioDecodeServer", targets: ["AudioDecodeServer"]),
        .executable(name: "AudioDecodeServiceRunner", targets: ["AudioDecodeServiceRunner"]),
        .library(name: "CodeHighlightCore", targets: ["CodeHighlightCore"]),
        .library(name: "CodeHighlightXPC", targets: ["CodeHighlightXPC"]),
        .library(name: "CodeHighlightServer", targets: ["CodeHighlightServer"]),
        .executable(name: "CodeHighlightServiceRunner", targets: ["CodeHighlightServiceRunner"]),
        .library(name: "LottieRenderCore", targets: ["LottieRenderCore"]),
        .library(name: "LottieRenderXPC", targets: ["LottieRenderXPC"]),
        .library(name: "LottieRenderServer", targets: ["LottieRenderServer"]),
        .library(name: "ModelPreviewCore", targets: ["ModelPreviewCore"]),
        .library(name: "ModelPreviewServer", targets: ["ModelPreviewServer"]),
        .library(name: "TLottie", targets: ["TLottie"]),
        .library(name: "WidgetEngineXPC", targets: ["WidgetEngineXPC"]),
        .library(name: "WidgetEngineServer", targets: ["WidgetEngineServer"]),
        .library(name: "WidgetServiceServer", targets: ["WidgetServiceServer"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformIsolation", path: "../PlatformIsolation"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
        .package(name: "WidgetRenderXPC", path: "../WidgetRenderXPC"),
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
        .package(name: "twidget", path: "../../third-party/twidget"),
    ],
    targets: [
        .target(
            name: "AudioDecodeCore",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ],
            path: "Sources/AudioDecodeCore"),
        .target(
            name: "AudioDecodeHelperCore",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ],
            path: "Sources/AudioDecodeHelperCore"),
        .target(
            name: "AudioDecodeXPC",
            dependencies: [
                "AudioDecodeCore",
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/AudioDecodeXPC"),
        .target(
            name: "AudioDecodeServer",
            dependencies: [
                "AudioDecodeCore",
                "AudioDecodeHelperCore",
                .product(name: "IsolatedXPC", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "PlatformAudioMac", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "IsolatedProcess", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/AudioDecodeServer"),
        .executableTarget(
            name: "AudioDecodeServiceRunner",
            dependencies: ["AudioDecodeServer"],
            path: "Sources/AudioDecodeServiceRunner"),
        .testTarget(
            name: "AudioDecodeHelperCoreTests",
            dependencies: [
                "AudioDecodeCore",
                "AudioDecodeHelperCore",
                .target(name: "AudioDecodeServer", condition: .when(platforms: [.macOS])),
                .product(name: "LoomWireBytes", package: "Loom"),
            ],
            path: "Tests/AudioDecodeHelperCoreTests"),
        .testTarget(
            name: "AudioDecodeXPCTests",
            dependencies: [
                "AudioDecodeCore",
                "AudioDecodeHelperCore",
                "AudioDecodeXPC",
                "AudioDecodeServer",
                .target(name: "AudioDecodeServiceRunner", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "IsolatedProcess", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "IsolatedServiceChecks", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "LoomWireBytes", package: "Loom"),
                .product(name: "TelegramRust", package: "TelegramRust"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/AudioDecodeXPCTests",
            linkerSettings: [.linkedFramework("AVFoundation", .when(platforms: [.macOS]))]),

        .target(
            name: "CodeHighlightCore",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ],
            path: "Sources/CodeHighlightCore"),
        .target(
            name: "CodeHighlightXPC",
            dependencies: [
                "CodeHighlightCore",
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/CodeHighlightXPC"),
        .target(
            name: "CodeHighlightTokenizerCore",
            dependencies: [
                "CodeHighlightCore",
                .product(name: "TelegramRust", package: "TelegramRust"),
            ],
            path: "Sources/CodeHighlightTokenizerCore"),
        .target(
            name: "HelperBootstrap",
            path: "Sources/HelperBootstrap"),
        .target(
            name: "CodeHighlightServer",
            dependencies: [
                .target(name: "HelperBootstrap", condition: .when(platforms: [.macOS])),
                "CodeHighlightCore",
                "CodeHighlightTokenizerCore",
                .product(name: "IsolatedXPC", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "IsolatedProcess", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/CodeHighlightServer"),
        .executableTarget(
            name: "CodeHighlightServiceRunner",
            dependencies: ["CodeHighlightServer"],
            path: "Sources/CodeHighlightServiceRunner"),
        .testTarget(name: "HighlightRecoveryTests", dependencies: ["CodeHighlightCore"]),
        .testTarget(name: "CodeHighlightFailurePolicyTests", dependencies: ["CodeHighlightXPC"]),
        .testTarget(
            name: "CodeHighlightCoreTests",
            dependencies: ["CodeHighlightCore", "CodeHighlightTokenizerCore", .product(name: "TelegramRust", package: "TelegramRust")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows], configuration: .debug))]),
        .testTarget(
            name: "CodeHighlightXPCTests",
            dependencies: [
                "CodeHighlightCore",
                "CodeHighlightServer",
                "CodeHighlightTokenizerCore",
                "CodeHighlightXPC",
                .target(name: "CodeHighlightServiceRunner", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "IsolatedProcess", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "IsolatedServiceChecks", package: "PlatformIsolation", condition: .when(platforms: [.windows])),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/CodeHighlightXPCTests"),

        .target(name: "ModelPreviewCore", dependencies: [
            .product(name: "ContentDigest", package: "BoundedInflate"),
            .product(name: "LoomModelPayload", package: "Loom"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "TelegramRust", package: "TelegramRust"),
        ]),
        .target(name: "ModelPreviewServer", dependencies: [
            "ModelPreviewCore",
            .product(name: "IsolatedXPC", package: "PlatformMac"),
            .product(name: "LoomGLTF", package: "Loom"),
            .product(name: "PlatformRasterMac", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "TelegramRust", package: "TelegramRust"),
        ]),
        .testTarget(name: "ModelPreviewClientTests", dependencies: [
            "ModelPreviewCore", "ModelPreviewServer", .product(name: "PlatformServices", package: "PlatformServices"),
        ]),
        .testTarget(name: "ModelPreviewCoreTests", dependencies: [
            "ModelPreviewCore", "ModelPreviewServer",
            .product(name: "BoundedInflate", package: "BoundedInflate"),
            .product(name: "Loom3D", package: "Loom"),
            .product(name: "LoomGLTF", package: "Loom"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ], exclude: ["Fixtures"]),
        .testTarget(name: "ModelPreviewMessagesTests", dependencies: [
            "ModelPreviewCore", "ModelPreviewServer",
            .product(name: "LoomGLTF", package: "Loom"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ]),
        .testTarget(name: "ModelPreviewReadersTests", dependencies: [
            "ModelPreviewServer",
            .product(name: "BoundedInflate", package: "BoundedInflate"),
            .product(name: "LoomGLTF", package: "Loom"),
            .product(name: "LoomModelPayload", package: "Loom"),
        ], exclude: ["Fixtures"]),

        .target(
            name: "TLottie",
            dependencies: ["TLottieNative"],
            path: "Sources/TLottie",
            publicHeadersPath: "include"),
        .target(name: "LottieRenderCore", dependencies: [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "LottieRenderHelper", dependencies: ["LottieRenderCore", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "LottieRenderCoreTests", dependencies: ["LottieRenderCore", "LottieRenderHelper", "LottieRenderXPC", .product(name: "PlatformServices", package: "PlatformServices")]),
        .target(
            name: "TLottieNative",
            cxxSettings: [.unsafeFlags(["-I\(tlottieHeaders)"])],
            linkerSettings: [
                .unsafeFlags(["-L" + (androidMedia ?? tlottieLibrary)]),
                .linkedLibrary(androidMedia == nil ? "tlottie" : "telegram_rust"),
            ] + ["ntdll", "userenv", "ws2_32", "dbghelp", "synchronization"].map { .linkedLibrary($0, .when(platforms: [.windows])) }),
        .target(
            name: "LottieRenderPortable",
            dependencies: [
                "LottieRenderCore",
                "LottieRenderHelper",
                "TLottieNative",
                .product(name: "BoundedInflateNative", package: "BoundedInflate"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ]),
        .target(
            name: "LottieRenderXPC",
            dependencies: [
                "LottieRenderCore",
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/LottieRenderXPC"),
        .target(
            name: "LottieRenderServer",
            dependencies: [
                "LottieRenderCore",
                "LottieRenderHelper",
                "HelperBootstrap",
                "TLottie",
                .product(name: "BoundedInflateNative", package: "BoundedInflate"),
                .product(name: "IsolatedXPC", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/LottieRenderServer"),
        .testTarget(
            name: "LottieRenderXPCTests",
            dependencies: [
                "LottieRenderXPC",
                "LottieRenderServer",
                "LottieRenderHelper",
                "LottieRenderPortable",
                "LottieRenderCore",
                "TLottie",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "BoundedInflateNative", package: "BoundedInflate"),
            ],
            path: "Tests/LottieRenderXPCTests",
            linkerSettings: [
                .unsafeFlags(["-L\(tlottieLibrary)"]),
                .linkedLibrary("tlottie"),
            ]),

        .target(
            name: "WidgetEngineContract",
            dependencies: [
                .product(name: "LoomWireBytes", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramRust", package: "TelegramRust"),
            ],
            path: "Sources/WidgetEngineContract"),
        .target(
            name: "WidgetEngineCore",
            dependencies: ["WidgetEngineContract"],
            path: "Sources/WidgetEngineCore"),
        .testTarget(
            name: "WidgetEngineCoreTests",
            dependencies: ["WidgetEngineContract", "WidgetEngineCore"],
            path: "Tests/WidgetEngineCoreTests"),
        .target(
            name: "WidgetEngineXPC",
            dependencies: [
                "WidgetEngineContract",
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "LoomApp", package: "Loom"),
                .product(name: "LoomWireBytes", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "WidgetRenderContract", package: "WidgetRenderXPC"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxProtocol", package: "WidgetSandbox"),
            ],
            path: "Sources/WidgetEngineXPC"),
        .target(
            name: "WidgetEngineServer",
            dependencies: [
                "WidgetEngineContract",
                "WidgetEngineCore",
                .product(name: "LoomAssetCore", package: "Loom"),
                .product(name: "LoomAssetWire", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "WidgetRenderContract", package: "WidgetRenderXPC"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxNova", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxProtocol", package: "WidgetSandbox"),
                .product(name: "LiteHTML", package: "twidget"),
                .product(name: "ServiceSandbox", package: "PlatformMac"),
            ],
            path: "Sources/WidgetEngineServer"),
        .testTarget(
            name: "WidgetEngineXPCTests",
            dependencies: [
                "WidgetEngineContract",
                "WidgetEngineXPC",
                "WidgetEngineServer",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "WidgetRenderContract", package: "WidgetRenderXPC"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxNova", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxProtocol", package: "WidgetSandbox"),
            ],
            path: "Tests/WidgetEngineXPCTests"),

        .target(
            name: "WidgetServiceServer",
            dependencies: [
                "WidgetEngineServer",
                .product(name: "IsolatedXPC", package: "PlatformMac"),
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "WidgetRenderContract", package: "WidgetRenderXPC"),
                .product(name: "WidgetRenderCore", package: "WidgetRenderXPC"),
                .product(name: "WidgetRenderServer", package: "WidgetRenderXPC"),
            ],
            path: "Sources/WidgetServiceServer"),
        .testTarget(
            name: "WidgetServiceTests",
            dependencies: [
                "WidgetServiceServer",
                "WidgetEngineContract",
                "WidgetEngineXPC",
                "WidgetEngineServer",
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "WidgetRenderContract", package: "WidgetRenderXPC"),
                .product(name: "WidgetRenderXPC", package: "WidgetRenderXPC"),
                .product(name: "WidgetRenderServer", package: "WidgetRenderXPC"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                .product(name: "WidgetSandboxNova", package: "WidgetSandbox"),
            ],
            path: "Tests/WidgetServiceTests"),
    ],
    cxxLanguageStandard: .cxx20
)

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

#if os(Linux) || os(Windows)
package.products.append(.executable(name: "ModelPreviewService", targets: ["ModelPreviewService"]))
package.targets.append(.executableTarget(name: "ModelPreviewService", dependencies: [
    "ModelPreviewCore", "ModelPreviewServer",
    .product(name: "IsolatedProcess", package: "PlatformIsolation"), .product(name: "PlatformServices", package: "PlatformServices"),
]))
for target in package.targets where target.name == "ModelPreviewMessagesTests" {
    target.dependencies += [.product(name: "IsolatedProcess", package: "PlatformIsolation"), .product(name: "IsolatedServiceChecks", package: "PlatformIsolation")]
}
let hasLottieService = true
let widgetSandbox = root.appendingPathComponent("third-party/widget-sandbox").path
let hasWidgetClient = !FileManager.default.fileExists(atPath: widgetSandbox)
    || (try? String(contentsOfFile: widgetSandbox + "/Package.swift", encoding: .utf8))?.contains("#if os(macOS)") == true
#else
let hasWidgetClient = false
let hasLottieService = androidMedia != nil
#endif

if hasLottieService {
    let service = "LottieRenderService"
    let parts: [Target.Dependency] = ["LottieRenderCore", "LottieRenderPortable", .product(name: "IsolatedProcess", package: "PlatformIsolation")]
    if androidMedia != nil {
        package.products.append(.library(name: service, type: .dynamic, targets: [service]))
        package.targets.append(.target(name: service, dependencies: parts, exclude: ["main.swift"]))
    } else {
        package.products.append(.executable(name: service, targets: [service]))
        package.targets.append(.executableTarget(name: service, dependencies: parts))
        package.targets.append(.testTarget(name: "LottieRenderProcessTests", dependencies: parts + [
            "LottieRenderHelper", "LottieRenderService", "LottieRenderXPC", .product(name: "BoundedInflateNative", package: "BoundedInflate"),
            .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
            .product(name: "PlatformServices", package: "PlatformServices"),
        ]))
    }
}

if portableOnly {
    var macOnly = ["HelperBootstrap", "LottieRenderServer", "LottieRenderXPCTests", "ModelPreviewCoreTests", "TLottie",
                   "WidgetEngineServer", "WidgetServiceServer", "WidgetServiceTests"] + (hasLottieService ? [] : ["LottieRenderPortable", "TLottieNative"])
    var macPackages: [String?] = ["PlatformMac", "twidget"]
    if !hasWidgetClient {
        macOnly += ["WidgetEngineXPC", "WidgetEngineXPCTests"]
        macPackages += ["WidgetRenderXPC", "WidgetSandbox"]
    }
    package.dependencies.removeAll {
        guard case let .fileSystem(name, _) = $0.kind else { return false }
        return macPackages.contains(name)
    }
    package.products.removeAll { macOnly.contains($0.name) || $0.name.hasSuffix("ServiceRunner") }
    package.products += ["AudioDecodeService", "CodeHighlightService"].map { .executable(name: $0, targets: [$0 + "Runner"]) }
    package.targets.removeAll { macOnly.contains($0.name) }
    for target in package.targets where target.name == "ModelPreviewServer" {
        target.exclude = ["ModelPreviewImportService.swift"]
    }
    for target in package.targets where target.name == "WidgetEngineXPCTests" {
        target.exclude = ["CallbackAdmissionTests.swift", "WidgetEngineServiceRig.swift", "WidgetEngineXPCTests.swift"]
    }
    for target in package.targets {
        target.dependencies.removeAll {
            switch $0 {
            case let .productItem(name, package, _, _): return package == "PlatformMac" || name == "WidgetSandboxNova"
            case let .targetItem(name, _), let .byNameItem(name, _): return macOnly.contains(name)
            @unknown default: return false
            }
        }
    }
}
