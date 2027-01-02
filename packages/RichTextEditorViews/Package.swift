// swift-tools-version: 5.9
import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let hasCore = !portableOnly || !engine.isEmpty
let hostLibrary = Context.environment["LOOM_HOST_LIBRARY"] ?? Context.packageDirectory + "/../Loom/Devkit/gpui/target/release"
let drawsPictures = portableOnly && ["libloom_gpui.so", "loom_gpui.lib"].contains { FileManager.default.fileExists(atPath: hostLibrary + "/" + $0) }
let core: Target.Dependency = .product(name: "RichTextEditorCore", package: portableOnly ? "TelegramEngine" : "RichTextEditor")
let colors: Target.Dependency = portableOnly ? .product(name: "Colors", package: "Strings") : .product(name: "SharedCore", package: "SharedCore")
let portableViews: [Target.Dependency] = [
    .product(name: "LoomSignalBridge", package: "SharedCore"),
    .product(name: "Strings", package: "Strings"),
]
let portablePackages: [Package.Dependency] = [
    .package(name: "TelegramEngine", path: engine), .package(name: "Strings", path: "../Strings"), .package(name: "SharedCore", path: "../SharedCore"),
]
let nativePackages: [Package.Dependency] = [
    .package(name: "LoomAppKit", path: "../LoomAppKit"),
    .package(name: "PlatformMac", path: "../PlatformMac"),
    .package(name: "SharedCore", path: "../SharedCore"),
    .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
]
let nativeViews: [Target.Dependency] = [.product(name: "MacPixels", package: "PlatformMac", condition: .when(platforms: [.macOS]))]
let macOnlyTests = [
    "Support/AppKitTestSupport.swift", "CanvasAppKitTests.swift", "DocumentInkTests.swift",
]
let portableOnlyTests = ["Support/PortableTestSupport.swift", "PortableEditorTests.swift", "PortableTextFlowTests.swift"]
let nativeTests: [Target.Dependency] = [
    .product(name: "LoomAppKit", package: "LoomAppKit"),
]

let products: [Product] = !hasCore ? [] : [
    .library(name: "RichTextEditorViews", targets: ["RichTextEditorViews"]),
]

let dependencies: [Package.Dependency] = !hasCore ? [] : (portableOnly ? portablePackages : nativePackages) + [
    .package(name: "PlatformServices", path: "../PlatformServices"),
    .package(name: "SwiftMath", path: "../SwiftMath"),
    .package(name: "TelegramTheme", path: "../TelegramTheme"),
    .package(name: "Loom", path: "../Loom"),
    .package(name: "LoomTelegram", path: "../LoomTelegram"),
] + (drawsPictures ? [.package(name: "LoomDesktop", path: "../Loom/Devkit/desktop")] : [])

let portableTargets: [Target] = [
    .target(name: "EditorButtonLayout"),
    .testTarget(name: "EditorButtonLayoutTests", dependencies: ["EditorButtonLayout"]),
    .target(name: "EditorButtonColors"),
    .testTarget(name: "EditorButtonColorsTests", dependencies: ["EditorButtonColors"]),
    .target(name: "EditorTextGeometry"),
    .testTarget(name: "EditorTextGeometryTests", dependencies: ["EditorTextGeometry"]),
]

let viewsTarget: Target = .target(
    name: "RichTextEditorViews",
    dependencies: [
        "EditorButtonLayout",
        "EditorButtonColors",
        "EditorTextGeometry",
        colors,
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "SwiftMath", package: "SwiftMath"),
        .product(name: "ThemeInk", package: "TelegramTheme"),
        .product(name: "LoomApp", package: "Loom"),
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomUI", package: "Loom"),
        .product(name: "LoomTelegram", package: "LoomTelegram"),
        core,
    ] + (portableOnly ? portableViews : nativeViews),
    exclude: ["Loom"],
    plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")])

let testDependencies: [Target.Dependency] = [
    "RichTextEditorViews",
    colors,
    .product(name: "PlatformServices", package: "PlatformServices"),
    .product(name: "LoomUI", package: "Loom"),
    .product(name: "LoomCore", package: "Loom"),
    core,
] + (portableOnly ? [.product(name: "LoomApp", package: "Loom")] : nativeTests) + (drawsPictures ? [.product(name: "LoomDesktopHost", package: "LoomDesktop"), .product(name: "LoomRenderer", package: "Loom")] : [])

let viewsTestTarget: Target = .testTarget(
    name: "RichTextEditorViewsTests",
    dependencies: testDependencies,
    exclude: portableOnly ? macOnlyTests : portableOnlyTests,
    swiftSettings: drawsPictures ? [.define("DRAWS_PICTURES")] : [])

let viewsTargets: [Target] = !hasCore ? [] : [viewsTarget, viewsTestTarget]

let package = Package(
    name: "RichTextEditorViews",
    platforms: [.macOS(.v10_13)],
    products: products,
    dependencies: dependencies,
    targets: portableTargets + viewsTargets
)
