// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("ApiCredentials", "../ApiCredentials"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("HiddenChats", "../HiddenChats"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("TelegramMedia", "../TelegramMedia"),
]

let exportArchive: Target = .target(
    name: "ExportArchive",
    dependencies: [.product(name: "TelegramRust", package: "TelegramRust")],
    path: "Sources/ExportArchive")

let exportArchiveTests: Target = .testTarget(
    name: "ExportArchiveTests",
    dependencies: ["ExportArchive"],
    path: "Tests/ExportArchiveTests")

let chatExport: Target = .target(
    name: "ChatExport",
    dependencies: [
        "ExportArchive",
        .product(name: "ChatPermissions", package: "ChatModeTypes"),
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "TelegramRust", package: "TelegramRust"),
    ],
    path: "Sources/ChatExport",
    resources: [.copy("Templates")])
let chatExportTests: Target = .testTarget(
    name: "ChatExportTests",
    dependencies: ["ChatExport", "ExportArchive", .product(name: "AccountTestSupport", package: "TelegramContext"), .product(name: "SharedCore", package: "SharedCore")],
    path: "Tests/ChatExportTests")
let chatExportUITests: Target = .testTarget(
    name: "ChatExportUITests",
    dependencies: [
        "ChatExportUI", "ChatExport",
        .product(name: "AccountTestSupport", package: "TelegramContext"),
        .product(name: "PlatformTestSupport", package: "PlatformServices"),
        .product(name: "UITestSupport", package: "TelegramUtils"),
        .product(name: "SharedCore", package: "SharedCore"),
        .product(name: "LoomCore", package: "Loom"),
    ],
    path: "Tests/ChatExportUITests")

let chatExportUI: Target = .target(
    name: "ChatExportUI",
    dependencies: [
        "ChatExport",
        "ExportArchive",
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomUI", package: "Loom"),
        .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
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
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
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
package.platforms = nil

if Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false {
    package.products.append(.library(name: "ChatExport", targets: ["ChatExport"]))
} else {
    package.products = []
    package.dependencies = [.package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")]
    package.targets = [exportArchive, exportArchiveTests, chatExport, chatExportTests]
    chatExport.dependencies = [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramRust", package: "TelegramRust")]
    chatExport.exclude = [
        "ChatExportHtmlWriter.swift", "ChatExportManager.swift", "ChatExportSelection.swift",
        "EncryptedExportSupport.swift", "ExportFileSaver.swift", "ExportJsonWriter.swift",
    ]
    chatExportTests.dependencies = ["ChatExport"]
    chatExportTests.path = "Tests/ChatExportTests/Overview"
}
}
