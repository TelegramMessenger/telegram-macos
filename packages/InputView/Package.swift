// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = !(Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
let nativePackages: [Package.Dependency] = portableOnly ? [] : [.package(name: "LoomAppKit", path: "../LoomAppKit")]
let nativeTests: [Target.Dependency] = portableOnly ? [] : [.product(name: "LoomAppKit", package: "LoomAppKit")]
let views = ["ChatInputTextView.swift", "ChatInputTextView+CaretlessSnapshot.swift", "EditableEmojiOverlay.swift", "EditableInputToken.swift", "EditablePlaceholderLabel.swift", "EditableQuoteDecoration.swift", "EditableSpoilerPresentation.swift", "NativeComposer.swift", "TextViewInteractions.swift"]
let viewTests = ["ComposerAttributeRefreshTests.swift", "ComposerHostingTests.swift", "ComposerMeasurementTests.swift", "InputMarkedPredictionReplaceTests.swift", "InputReentrantEditTests.swift", "InputRightToLeftSelectionTests.swift", "InputUndoLimitTests.swift", "PastedTokenClipboardTests.swift", "TestEditor.swift", "TextInputAttributeIdentityTests.swift", "TextLinkDetectionTests.swift"]

let package: Package
if portableOnly && !hasEngine {
package = Package(name: "InputView", targets: [
    .target(name: "InputView", path: "Sources/InputView/Portable"),
    .testTarget(name: "InputViewTests", dependencies: ["InputView"], path: "Tests/InputViewTests/Portable"),
])
} else {
package = Package(
    name: "InputView",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "InputView", targets: ["InputView"])],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "SharedCore", path: "../SharedCore"),
    ] + nativePackages,
    targets: [
        .target(
            name: "InputView",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
                .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "SharedCore", package: "SharedCore"),
            ],
            exclude: ["Loom"] + (portableOnly ? views : ["PortableComposer.swift"]),
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "InputViewTests",
            dependencies: ["InputView", .product(name: "LoomUI", package: "Loom"), .product(name: "SharedCore", package: "SharedCore")] + nativeTests,
            exclude: portableOnly ? viewTests : ["PortableComposerTests.swift"]),
    ]
)
}
