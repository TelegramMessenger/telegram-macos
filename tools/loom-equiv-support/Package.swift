// swift-tools-version: 5.9
import Foundation
import PackageDescription

let fixtures: [String] = []
let localizationDependencies: [String] = []
let calendarDependencies: [Package.Dependency] = fixtures.contains("CalendarPickerFixture") ? [.package(path: "../packages/CalendarUtils")] : []
let hasIdentifiedEquatable = FileManager.default.fileExists(atPath: Context.packageDirectory + "/../packages/IdentifiedEquatable/Package.swift")
let identifiedPackage: [Package.Dependency] = hasIdentifiedEquatable ? [.package(path: "../packages/IdentifiedEquatable")] : []
let identifiedTarget: [Target.Dependency] = hasIdentifiedEquatable ? ["IdentifiedEquatable"] : []
let usesLoginWidget = fixtures.contains("LoginWidgetFixture")
let fixtureExtraDependencies: [String: [Target.Dependency]] = [
    "CalendarPickerFixture": ["CalendarUtils"],
    "LoginWidgetFixture": ["LoomNative"],
]

let fixtureDependencies: [Target.Dependency] = [
    "Localization", "Strings", "TelegramCore", "LoomTelegram", .product(name: "LoomCore", package: "Loom"),
    .product(name: "LoomUI", package: "Loom"), .product(name: "SwiftSignalKit", package: "SSignalKit"),
] + identifiedTarget

let package = Package(
    name: "ScreenEquivalence",
    platforms: [.macOS(.v10_13)],
    dependencies: [
        .package(path: "../packages/Loom"),
        .package(path: "../packages/LoomTelegram"),
        .package(path: "../packages/Strings"),
        .package(path: "../packages/NumberPluralization"),
        .package(path: usesLoginWidget ? "../submodules/telegram-ios/submodules/SSignalKit" : "../SSignalKit"),
    ] + identifiedPackage + localizationDependencies.map { .package(path: "../packages/" + $0) } + calendarDependencies + (usesLoginWidget ? [.package(path: "../packages/LoomNative")] : []),
    targets: [
        .target(name: "TelegramCore"),
        .target(name: "Localization", dependencies: [
            "TelegramCore", "Strings", "NumberPluralization", .product(name: "SwiftSignalKit", package: "SSignalKit"),
        ] + identifiedTarget + localizationDependencies.map { .byName(name: $0) }),
        .executableTarget(name: "snapshot", dependencies: fixtures.map { .target(name: $0) } + [
            "Localization", "TelegramCore", "LoomTelegram",
            .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
        ]),
    ] + fixtures.map { name in
        .target(name: name, dependencies: fixtureDependencies + (fixtureExtraDependencies[name] ?? []))
    }
)
