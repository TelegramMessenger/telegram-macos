import Cocoa
import LoomAppKit
import ColorPalette
import ThemeSettings
import TelegramContext
import LockdownMode
import Postbox

public struct MediaLottieRenderer {
    public let endFrame: () -> Int32
    public let renderFrameIfPossible: (Int32, inout [UInt8], Int32, Int32, Int32) -> Bool
    public init(endFrame: @escaping () -> Int32, renderFrameIfPossible: @escaping (Int32, inout [UInt8], Int32, Int32, Int32) -> Bool) {
        self.endFrame = endFrame; self.renderFrameIfPossible = renderFrameIfPossible
    }
}
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
#if DEBUG
import TelegramMediaImages
#endif

public struct MediaRenderHooks {
    public let themePreview: (ColorPalette, Wallpaper, TableBackgroundMode) -> CGImage
    public let drawBackground: (TableBackgroundMode, ColorPalette, Bool, NSRect, CGContext) -> Void
    public let topicIcon: (NSSize, [NSColor], [NSColor], String) -> CGContext
    public let interactiveSymbolData: (String, Bool) -> Signal<[(String, Data?, TelegramMediaFile)], NoError>
    public let savePanel: (String, String, Window, String?) -> Void
    public let showSavedPathSuccess: (String) -> Void
    public let confirmLockdownCategory: (Window, LockdownMode.Category, LockdownMode.Scope, String, String, String, String, Bool, @escaping (Bool) -> Void) -> Void
    public let alert: (Window, String) -> Void
    public let toast: (Window, String, String?, (() -> Void)?) -> Void
    public let fetchArchiveMediaResource: (LocalFileArchiveMediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>
    public let interactivelyFetched: (any AccountContextProtocol, MediaFetchCategory, MessageId, AnyMediaReference, MediaResourceReference, IndexSet, MediaResourceStatsCategory, Bool) -> Signal<Void, NoError>
    public let cancelInteractiveFetches: (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Void
    public let toggleInteractiveFetchPaused: (any AccountContextProtocol, String, Bool) -> Void
    public let fetchStatus: (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Signal<MediaResourceStatus, NoError>
    public let presentStickerPreview: (QuickPreviewSource, Window, any AccountContextProtocol, QuickPreviewTarget?, Bool) -> Bool
    public let wallpaperSVGImage: (Data, CGSize, (CGImage, CGSize)?, CGFloat, @escaping (CGImage?) -> Void) -> Disposable
    public let requiresPDFService: (Data, Bool) -> Bool
    public let renderReceivedPDFPreview: (Data, @escaping (NSImage?) -> Void) -> Disposable
    public let makeLottieRendererFromData: (Data, Int32?, Int) -> MediaLottieRenderer?

    public init(themePreview: @escaping (ColorPalette, Wallpaper, TableBackgroundMode) -> CGImage,
                drawBackground: @escaping (TableBackgroundMode, ColorPalette, Bool, NSRect, CGContext) -> Void,
                topicIcon: @escaping (NSSize, [NSColor], [NSColor], String) -> CGContext,
                interactiveSymbolData: @escaping (String, Bool) -> Signal<[(String, Data?, TelegramMediaFile)], NoError> = { _, _ in .complete() },
                savePanel: @escaping (String, String, Window, String?) -> Void = { _, _, _, _ in },
                showSavedPathSuccess: @escaping (String) -> Void = { _ in },
                confirmLockdownCategory: @escaping (Window, LockdownMode.Category, LockdownMode.Scope, String, String, String, String, Bool, @escaping (Bool) -> Void) -> Void = { _, _, _, _, _, _, _, _, completion in completion(false) },
                alert: @escaping (Window, String) -> Void = { _, _ in },
                toast: @escaping (Window, String, String?, (() -> Void)?) -> Void = { _, _, _, _ in },
                fetchArchiveMediaResource: @escaping (LocalFileArchiveMediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> = { _ in .complete() },
                interactivelyFetched: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, AnyMediaReference, MediaResourceReference, IndexSet, MediaResourceStatsCategory, Bool) -> Signal<Void, NoError> = { _, _, _, _, _, _, _, _ in .complete() },
                cancelInteractiveFetches: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Void = { _, _, _, _ in },
                toggleInteractiveFetchPaused: @escaping (any AccountContextProtocol, String, Bool) -> Void = { _, _, _ in },
                fetchStatus: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Signal<MediaResourceStatus, NoError> = { _, _, _, _ in .single(.Local) },
                presentStickerPreview: @escaping (QuickPreviewSource, Window, any AccountContextProtocol, QuickPreviewTarget?, Bool) -> Bool = { _, _, _, _, _ in false },
                wallpaperSVGImage: @escaping (Data, CGSize, (CGImage, CGSize)?, CGFloat, @escaping (CGImage?) -> Void) -> Disposable = { _, _, _, _, completion in completion(nil); return EmptyDisposable },
                requiresPDFService: @escaping (Data, Bool) -> Bool = { _, _ in false },
                renderReceivedPDFPreview: @escaping (Data, @escaping (NSImage?) -> Void) -> Disposable = { _, completion in completion(nil); return EmptyDisposable },
                makeLottieRendererFromData: @escaping (Data, Int32?, Int) -> MediaLottieRenderer? = { _, _, _ in nil }) {
        self.themePreview = themePreview
        self.drawBackground = drawBackground
        self.topicIcon = topicIcon
        self.interactiveSymbolData = interactiveSymbolData
        self.savePanel = savePanel
        self.showSavedPathSuccess = showSavedPathSuccess
        self.confirmLockdownCategory = confirmLockdownCategory
        self.alert = alert
        self.toast = toast
        self.fetchArchiveMediaResource = fetchArchiveMediaResource
        self.interactivelyFetched = interactivelyFetched
        self.cancelInteractiveFetches = cancelInteractiveFetches
        self.toggleInteractiveFetchPaused = toggleInteractiveFetchPaused
        self.fetchStatus = fetchStatus
        self.presentStickerPreview = presentStickerPreview
        self.wallpaperSVGImage = wallpaperSVGImage
        self.requiresPDFService = requiresPDFService
        self.renderReceivedPDFPreview = renderReceivedPDFPreview
        self.makeLottieRendererFromData = makeLottieRendererFromData
    }

    private static var installed: MediaRenderHooks?

    public static var shared: MediaRenderHooks {
        guard let hooks = installed else { fatalError("MediaRenderHooks.install must be called before the media pipeline is used") }
        return hooks
    }

    public static func install(_ hooks: MediaRenderHooks) {
        installed = hooks
        MediaFetchPolicyHooks.install(MediaFetchPolicyHooks(confirmLockdownCategory: hooks.confirmLockdownCategory, alert: hooks.alert, toast: hooks.toast, interactivelyFetched: hooks.interactivelyFetched, cancelInteractiveFetches: hooks.cancelInteractiveFetches, toggleInteractiveFetchPaused: hooks.toggleInteractiveFetchPaused, fetchStatus: hooks.fetchStatus))
        MediaFileSavingHooks.install(MediaFileSavingHooks(savePanel: hooks.savePanel, showSavedPathSuccess: hooks.showSavedPathSuccess))
        StickerPreviewHooks.install(StickerPreviewHooks(presentStickerPreview: hooks.presentStickerPreview))
    }
}
