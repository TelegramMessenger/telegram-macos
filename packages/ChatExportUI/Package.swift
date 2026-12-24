// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("ApiCredentials", "../ApiCredentials"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
]

let exportArchive: Target = .target(
    name: "ExportArchive",
    dependencies: [.product(name: "ContentDigest", package: "BoundedInflate")],
    path: "Sources/ExportArchive")

let exportArchiveTests: Target = .testTarget(
    name: "ExportArchiveTests",
    dependencies: ["ExportArchive", .product(name: "ContentDigest", package: "BoundedInflate")],
    path: "Tests/ExportArchiveTests")

let chatExport: Target = .target(
    name: "ChatExport",
    dependencies: [
        "ExportArchive",
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "PlatformServices", package: "PlatformServices"),
    ],
    path: "Sources/ChatExport",
    resources: [.copy("Templates")])
let chatExportTests: Target = .testTarget(
    name: "ChatExportTests",
    dependencies: ["ChatExport", "ExportArchive", .product(name: "SharedCore", package: "SharedCore")],
    path: "Tests/ChatExportTests")
let chatExportUITests: Target = .testTarget(
    name: "ChatExportUITests",
    dependencies: [
        "ChatExportUI",
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "TelegramContext", package: "TelegramContext"),
        .product(name: "InputDataUI", package: "InputDataUI"),
        .product(name: "LoomCore", package: "Loom"),
    ],
    path: "Tests/ChatExportUITests")

let chatExportUI: Target = .target(
    name: "ChatExportUI",
    dependencies: [
        "ChatExport",
        "ExportArchive",
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit")
    ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
    path: "Sources/ChatExportUI",
    exclude: ["Loom"],
    plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")])

let package = Package(
    name: "ChatExportUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatExportUI", targets: ["ChatExportUI"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"), .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        exportArchive,
        chatExport,
        chatExportUI,
        exportArchiveTests,
        chatExportTests,
        chatExportUITests,
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
package.platforms = nil
package.products = engine.isEmpty ? [] : [.library(name: "ChatExport", targets: ["ChatExport"])]
package.dependencies = [.package(name: "BoundedInflate", path: "../BoundedInflate"), .package(name: "PlatformServices", path: "../PlatformServices")]
package.targets = [exportArchive, exportArchiveTests, chatExport, chatExportTests]

if engine.isEmpty {
    chatExport.dependencies = [.product(name: "PlatformServices", package: "PlatformServices")]
    chatExport.exclude = [
        "ChatExportHtmlWriter.swift", "ChatExportManager.swift", "ChatExportSelection.swift",
        "EncryptedExportSupport.swift", "ExportJsonWriter.swift",
    ]
    chatExportTests.dependencies = ["ChatExport"]
    chatExportTests.path = "Tests/ChatExportTests/Overview"
} else {
    package.dependencies.append(.package(name: "SharedCore", path: "../SharedCore"))
}
}
