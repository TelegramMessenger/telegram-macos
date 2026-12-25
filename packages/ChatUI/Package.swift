// swift-tools-version:5.9

import PackageDescription
import Foundation

let coreLibraries: [(path: String, name: String)] = [
    ("webrtc/build/webrtc", "mac_framework_objc_static"),
    ("openssl/build/openssl/lib", "ssl"),
    ("openssl/build/openssl/lib", "crypto"),
    ("ffmpeg/build/ffmpeg/lib", "avformat"),
    ("ffmpeg/build/ffmpeg/lib", "avcodec"),
    ("ffmpeg/build/ffmpeg/lib", "swresample"),
    ("ffmpeg/build/ffmpeg/lib", "avutil"),
    ("OpenH264/build/output/lib", "openh264"),
    ("libvpx/build/libvpx/lib", "vpx"),
    ("dav1d/build/dav1d/lib", "dav1d"),
    ("libopus/build/libopus/lib", "opus"),
    ("Mozjpeg/build", "jpeg"),
    ("libwebp/build/libwebp/lib", "webpdemux"),
    ("libwebp/build/libwebp/lib", "webpdecoder"),
    ("libwebp/build/libwebp/lib", "webp"),
    ("libwebp/build/libwebp/lib", "sharpyuv"),
    ("tde2e/build/tde2e/lib", "tde2e"),
    ("tde2e/build/tde2e/lib", "tdutils"),
]
let coreXprojects = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../core-xprojects").standardized
let coreLinkerFlags: [String] = coreLibraries.flatMap { ["-L", coreXprojects.appendingPathComponent($0.path).path, "-l\($0.name)"] }

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let richTextEditor: Package.Dependency = portableOnly ? .package(name: "TelegramEngine", path: engine) : .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor")
let richTextCore: Target.Dependency = .product(name: "RichTextEditorCore", package: portableOnly ? "TelegramEngine" : "RichTextEditor")

let deps: [(String, String)] = [
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("SharedCore", "../SharedCore"),
    ("ChatCore", "../ChatCore"),
    ("ChatDrawnRows", "../ChatDrawnRows"),
    ("ChatHeaderPanels", "../ChatHeaderPanels"),
    ("ChatCompactRows", "../ChatCompactRows"),
    ("ChatMessageContent", "../ChatMessageContent"),
    ("ChatInputPanel", "../ChatInputPanel"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("HiddenChats", "../HiddenChats"),
    ("DocumentXPC", "../DocumentXPC"),
    ("LockdownMode", "../LockdownMode"),
    ("SceneEffects", "../SceneEffects"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramLinks", "../TelegramLinks"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("TelegramHelpers", "../TelegramHelpers"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatHistoryPosition", "../ChatHistoryPosition"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("InputTextView", "../InputTextView"),
    ("InstantPageRendering", "../InstantPageRendering"),
    ("LocalAnimations", "../LocalAnimations"),
    ("MediaRecorder", "../MediaRecorder"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("RichTextEditorViews", "../RichTextEditorViews"),
    ("HTMLBubbles", "../HTMLBubbles"),
    ("AppAnalytics", "../AppAnalytics"),
    ("HostedRows", "../HostedRows"),
]

let package = Package(
    name: "ChatUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatUI", targets: ["ChatUI"]),
    ],
    dependencies: [
        .package(name: "LoomWidgets", path: "../LoomWidgets"), .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "UniqueGiftBackground", path: "../UniqueGiftBackground"),
        .package(path: "../LottiePlayer"),
        .package(name: "AIAssistantUI", path: "../AIAssistantUI"),
        .package(name: "LocalAgent", path: "../../tools/agent-harness/Packages/LocalAgent"),
        .package(name: "ImageDecodeXPC", path: "../ImageDecodeXPC"),
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "MediaDecodeXPC", path: "../MediaDecodeXPC"),
        .package(name: "HLSPlayback", path: "../HLSPlayback"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "WidgetSandbox", path: "../../third-party/widget-sandbox"),
        richTextEditor,
        .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "OpusBinding", path: "../../submodules/telegram-ios/submodules/OpusBinding"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(name: "ChatPeerRules", dependencies: ["SharedCore"]),
        .testTarget(name: "ChatPeerRulesTests", dependencies: ["ChatPeerRules", "SharedCore"]),
        .target(name: "ChatPollRules", dependencies: [.product(name: "SharedCore", package: "SharedCore")]),
        .testTarget(name: "ChatPollRulesTests", dependencies: ["ChatPollRules", .product(name: "SharedCore", package: "SharedCore")]),
        .target(
            name: "ChatUI",
            dependencies: [
                "ChatPeerRules",
                "ChatPollRules",
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
                .product(name: "ChatPermissions", package: "ChatModeTypes"), .product(name: "InteractiveDiamond", package: "SceneEffects", condition: .when(platforms: [.macOS])),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomNavigation", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
                .product(name: "WidgetSandbox", package: "WidgetSandbox"),
                richTextCore,
                .product(name: "InputView", package: "InputView"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ChatUI",
            exclude: ["Loom"],
            linkerSettings: [
                .linkedFramework("Speech", .when(platforms: [.macOS])),
            ], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(name: "ChatUITests", dependencies: [.product(name: "PlatformMac", package: "PlatformMac"), "ChatPollRules", "ChatUI", .product(name: "ChatMessageContent", package: "ChatMessageContent"), .product(name: "ChatHeaderPanels", package: "ChatHeaderPanels"), .product(name: "ChatInputPanel", package: "ChatInputPanel"), .product(name: "ChatDictation", package: "ChatInputPanel"), .product(name: "OnDeviceSpeech", package: "OnDeviceSpeech"), .product(name: "InlineStickerLayer", package: "InlineStickerLayer"), .product(name: "InlineStickers", package: "InlineStickerLayer"), .product(name: "InlineText", package: "InlineStickerLayer"), .product(name: "RichTextEditorViews", package: "RichTextEditorViews"), .product(name: "LoomWidgets", package: "LoomWidgets"), .product(name: "HostedRows", package: "HostedRows"), .product(name: "TelegramContext", package: "TelegramContext"), .product(name: "AppAnalytics", package: "AppAnalytics"), richTextCore, .product(name: "ChatModeTypes", package: "ChatModeTypes"), .product(name: "InputDataUI", package: "InputDataUI"), .product(name: "LoomCore", package: "Loom"), .product(name: "ChatHistoryModel", package: "ChatHistoryModel"), .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"), .product(name: "MediaDecodeServer", package: "MediaDecodeXPC"), .product(name: "HLSPlayback", package: "HLSPlayback", condition: nil), .product(name: "TelegramMedia", package: "TelegramMedia", condition: nil), .product(name: "InstantPageRendering", package: "InstantPageRendering", condition: nil), .product(name: "TelegramUtils", package: "TelegramUtils", condition: nil), .product(name: "SharedCore", package: "SharedCore"), .product(name: "SceneEffects", package: "SceneEffects", condition: nil), .product(name: "TelegramTheme", package: "TelegramTheme", condition: nil), .product(name: "LocalAnimations", package: "LocalAnimations", condition: nil), .product(name: "UniqueGiftBackground", package: "UniqueGiftBackground"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomTelegram", package: "LoomTelegram"),
            .product(name: "ImageDecodeServer", package: "ImageDecodeXPC"),
            .product(name: "LoomNavigation", package: "Loom"),
            .product(name: "AIAssistantUI", package: "AIAssistantUI"),
            .product(name: "ChatCompactRows", package: "ChatCompactRows"),
            .product(name: "ChatDrawnRows", package: "ChatDrawnRows"),
            .product(name: "FeatureNavigation", package: "FeatureNavigation"), .product(name: "HiddenChats", package: "HiddenChats"),
            .product(name: "ChatPermissions", package: "ChatModeTypes"),
            .product(name: "PeerPresenceRefresh", package: "TelegramUtils"),
            .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
            .product(name: "LottiePlayer", package: "LottiePlayer"),
            .product(name: "MediaRecorder", package: "MediaRecorder"),
            .product(name: "OpusBinding", package: "OpusBinding"),
            .product(name: "LocalAgent", package: "LocalAgent"),
            .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "LoomAppKit", package: "LoomAppKit"), .product(name: "LoomTelegramAPI", package: "LoomTelegramAPI"),
        ], path: "Tests/ChatUITests",
            linkerSettings: [
                .unsafeFlags(coreLinkerFlags),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedLibrary("z"),
                .linkedLibrary("bz2"),
                .linkedLibrary("iconv"),
                .linkedLibrary("c++"),
            ]),
    ]
)

if portableOnly {
if engine.isEmpty {
    FileHandle.standardError.write(Data("TELEGRAM_ENGINE is not set: run tools/engine/stage.py <folder> and set it to the absolute path of that folder\n".utf8))
    exit(1)
}
let testPackages = ["AIAssistantUI", "HLSPlayback", "LocalAgent", "LoomAppKit", "LoomWidgets", "OpusBinding", "PlatformMac"]
package.dependencies.removeAll { testPackages.contains($0.name ?? "") }
let macOnlyTests = [
    "AudioRendererIdleStopTests", "ChatCompactMarkupAndLogMacTests", "ChatDictationRevealMacTests", "ChatDrawnRowRightToLeftStatusMacTests",
    "ChatHistoryMediaModeHostMacTests", "ChatHistoryScrollerGestureMacTests", "ChatHistoryWheelBounceTests",
    "ChatInputChipsGrowthTests", "ChatInputComposerMotionMacTests", "ChatInputDocumentLoomTests",
    "ChatLoomDrawnHostTextMacTests", "ChatLoomDrawnWebpageMacTests", "ChatLoomHistoryListSparseMacTests", "ChatLoomHistoryRowMotionTests", "ChatLoomLiveRowsMacTests",
    "ChatLoomTextBubbleMacTests", "ChatPreviewMacSupport", "ChatPreviewParagraphMacTests", "ChatPreviewRowMacTests",
    "ChatSelectionCoordinatesMacTests", "StarsEmitterPauseMacTests",
]
// They need something that Linux doesn't have yet: row pins on the headless surface (ChatHistoryHeadersTests, ChatHistoryMidRunSplitTests: LoomDesktop's surface), the leases of a replaced document's rows (ChatLazyRowLeaseTests: a Loom change), the copy key on Linux (ChatHistoryCopySelectionTests: copy-selected-text, PortableHost), the clear button of the search field for the screen reader (ChatSearchClearButtonTests: LoomSearchField), the pointer of the recording panel in the window's top-down space (ChatRecordingPointerTests: branch recording-panel-pointer), and a package: the assistant's screens, the Opus writer, the HLS player, the picture and film decoders in the test process, keys for widgets, the size of the heap.
let waitingTests = [
    "AssistantSendConfirmationTests", "ChatAudioFileTranscriptionTests", "ChatHLSFragmentTimingTests", "ChatHistoryCopySelectionTests", "ChatHistoryHeadersTests", "ChatHistoryMidRunSplitTests", "ChatLazyRowLeaseTests", "ChatRecordingPointerTests", "ChatSearchClearButtonTests", "ChatSentVideoFrameTests", "ChatWidgetKeyboardTests", "ImageDecodeFixture", "LottieFrameCacheMemoryTests", "StickerShimmerMaskTests",
]
for target in package.targets {
    target.dependencies.removeAll {
        guard case let .productItem(name, from, _, _) = $0 else { return false }
        return ["InteractiveDiamond", "ImageDecodeServer", "MediaDecodeServer"].contains(name) || testPackages.contains(from ?? "")
    }
    if target.name == "ChatUITests" {
        target.dependencies.append(.product(name: "ThemeTestSupport", package: "TelegramTheme"))
        (target.exclude, target.linkerSettings) = ((macOnlyTests + waitingTests).map { $0 + ".swift" }, nil)
    }
}
}
