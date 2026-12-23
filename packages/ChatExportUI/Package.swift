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

let chatExportUITests: Target = .testTarget(
    name: "ChatExportUITests",
    dependencies: [
        "ChatExportUI",
        "ExportArchive",
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "TelegramContext", package: "TelegramContext"),
        .product(name: "InputDataUI", package: "InputDataUI"),
        .product(name: "LoomCore", package: "Loom"),
    ],
    path: "Tests/ChatExportUITests")

let chatExportUI: Target = .target(
    name: "ChatExportUI",
    dependencies: [
        "ExportArchive",
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomUI", package: "Loom"), .product(name: "LoomAppKit", package: "LoomAppKit")
    ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
    path: "Sources/ChatExportUI",
    exclude: ["Loom"],
    resources: [.copy("Templates")],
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
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        exportArchive,
        chatExportUI,
        exportArchiveTests,
        chatExportUITests,
    ]
)

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
package.platforms = nil
package.products = []
package.dependencies = [.package(name: "BoundedInflate", path: "../BoundedInflate")]
package.targets = [exportArchive, exportArchiveTests, chatExportUI, chatExportUITests]

chatExportUI.dependencies = []
chatExportUI.plugins = nil
chatExportUI.exclude += [
    "ChatExportController.swift", "ChatExportHtmlWriter.swift", "ChatExportLoomScreens.swift",
    "ChatExportManager.swift", "ChatExportSelection.swift", "EncryptedExport.swift", "EncryptedExportSupport.swift",
    "ExportJsonWriter.swift", "RunningExport.swift", "Strings+ChatExportUI.swift",
]
chatExportUITests.dependencies = ["ChatExportUI"]
chatExportUITests.path = "Tests/ChatExportUITests/Overview"
}
