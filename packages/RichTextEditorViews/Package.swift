// swift-tools-version: 5.9
import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
let otherSystemSources = ["PortableEditor.swift"]
#else
let portableOnly = true
let otherSystemSources = [
    "NativeEditor.swift",
    "RichTextEditorView.swift",
    "Canvas/BlockPaint.swift",
    "Canvas/CanvasMediaSelectionSurface.swift",
    "Canvas/SpoilerEffectView.swift",
    "Canvas/DocumentCanvasView.swift",
    "Canvas/DocumentCanvasView+Decorations.swift",
    "Canvas/DocumentCanvasView+EditMenu.swift",
    "Canvas/DocumentCanvasView+EditMenuActions.swift",
    "Canvas/DocumentCanvasView+Emoji.swift",
    "Canvas/DocumentCanvasView+Interaction.swift",
    "Canvas/DocumentCanvasView+MediaBlocks.swift",
    "Canvas/DocumentCanvasView+MediaGroup.swift",
    "Canvas/DocumentCanvasView+Spoilers.swift",
    "Canvas/DocumentCanvasView+TableControls.swift",
]
#endif

let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let hasCore = !portableOnly || !engine.isEmpty
let core: Target.Dependency = .product(name: "RichTextEditorCore", package: portableOnly ? "TelegramEngine" : "RichTextEditor")
let colors: Target.Dependency = portableOnly ? .product(name: "Colors", package: "Strings") : .product(name: "SharedCore", package: "SharedCore")
let portablePackages: [Package.Dependency] = [.package(name: "TelegramEngine", path: engine), .package(name: "Strings", path: "../Strings")]
let nativePackages: [Package.Dependency] = [
    .package(name: "LoomAppKit", path: "../LoomAppKit"),
    .package(name: "PlatformMac", path: "../PlatformMac"),
    .package(name: "SharedCore", path: "../SharedCore"),
    .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
    .package(name: "SwiftMath", path: "../SwiftMath"),
]
let nativeEditorTests = ["Support/AppKitTestSupport.swift"] + [
    "BlockBoxTests", "BlockLayoutTests", "ButtonRowTests", "CanvasAccessibilityHitTests", "CanvasAccessibilityTests",
    "CanvasCaretPresentationTests", "CanvasCharacterFormatTests", "CanvasFacadeTests", "CanvasKeyInputTests", "CanvasMarkedTextTests",
    "CanvasMediaBlockTests", "CanvasMediaGroupTests", "CanvasMediaReconciliationTests", "CanvasMediaUpdateProviderTests", "CanvasMouseSelectionTests",
    "CanvasPullQuoteInputTests", "CanvasSelectionMenuTests", "CanvasSingleMediaResizeTests", "CanvasSliderSelectionTests", "CanvasTableCommandTests",
    "CanvasTextInputClientTests", "CodeLanguageRegionTests", "DocumentInkTests", "DocumentReplayTests", "EditorAppearanceTests",
    "EditorMenuEventTests", "EditorSpoilerTests", "EmojiTests", "FacadeFocusTests", "ListRenderingTests",
    "MapperTests", "SpoilerTests", "StyleSheetTests", "SyntaxHighlightTests", "TableBlockBoxTests",
].map { $0 + ".swift" }
let nativeTests: [Target.Dependency] = [
    .product(name: "LoomAppKit", package: "LoomAppKit"),
    .product(name: "PlatformFormulaMac", package: "PlatformMac"),
    .product(name: "SwiftMath", package: "SwiftMath"),
]

let products: [Product] = !hasCore ? [] : [
    .library(name: "RichTextEditorViews", targets: ["RichTextEditorViews"]),
]

let dependencies: [Package.Dependency] = !hasCore ? [] : (portableOnly ? portablePackages : nativePackages) + [
    .package(name: "PlatformServices", path: "../PlatformServices"),
    .package(name: "TelegramTheme", path: "../TelegramTheme"),
    .package(name: "Loom", path: "../Loom"),
    .package(name: "LoomTelegram", path: "../LoomTelegram"),
]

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
        .product(name: "ThemeInk", package: "TelegramTheme"),
        .product(name: "LoomCore", package: "Loom"),
        .product(name: "LoomUI", package: "Loom"),
        .product(name: "LoomTelegram", package: "LoomTelegram"),
        core,
    ],
    exclude: ["Loom"] + otherSystemSources,
    plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")])

let testDependencies: [Target.Dependency] = [
    "RichTextEditorViews",
    colors,
    .product(name: "LoomUI", package: "Loom"),
    .product(name: "LoomCore", package: "Loom"),
    core,
] + (portableOnly ? [] : nativeTests)

let viewsTestTarget: Target = .testTarget(
    name: "RichTextEditorViewsTests",
    dependencies: testDependencies,
    exclude: portableOnly ? nativeEditorTests : [])

let viewsTargets: [Target] = !hasCore ? [] : [viewsTarget, viewsTestTarget]

let package = Package(
    name: "RichTextEditorViews",
    platforms: [.macOS(.v10_13)],
    products: products,
    dependencies: dependencies,
    targets: portableTargets + viewsTargets
)
