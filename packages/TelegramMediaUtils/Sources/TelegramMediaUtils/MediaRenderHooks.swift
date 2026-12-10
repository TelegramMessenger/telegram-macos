import Cocoa
import TGUIKit
import ColorPalette
import ThemeSettings
import TelegramContext
import LockdownChatAuth
import LockdownMode
import MediaFetchPolicy
import MediaFileSaving
import Postbox
import StickerPreview
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import WallpaperMedia

public struct MediaRenderHooks {
    public let themePreview: (ColorPalette, Wallpaper, TableBackgroundMode) -> CGImage
    public let drawBackground: (TableBackgroundMode, ColorPalette, Bool, NSRect, CGContext) -> Void
    public let topicIcon: (NSSize, [NSColor], [NSColor], String) -> DrawingContext
    public let interactiveSymbolData: (String, Bool) -> Signal<[(String, Data?, TelegramMediaFile)], NoError>
    public let savePanel: (String, String, Window, String?) -> Void
    public let showSavedPathSuccess: (String) -> Void
    public let confirmLockdownCategory: (Window, LockdownMode.Category, LockdownMode.Scope, String, String, String, String, Bool, @escaping (Bool) -> Void) -> Void
    public let alert: (Window, String) -> Void
    public let fetchArchiveMediaResource: (LocalFileArchiveMediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>
    public let interactivelyFetched: (any AccountContextProtocol, MediaFetchCategory, MessageId, AnyMediaReference, MediaResourceReference, IndexSet, MediaResourceStatsCategory, Bool) -> Signal<Void, NoError>
    public let cancelInteractiveFetches: (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Void
    public let toggleInteractiveFetchPaused: (any AccountContextProtocol, String, Bool) -> Void
    public let fetchStatus: (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Signal<MediaResourceStatus, NoError>
    public let presentStickerPreview: (ModalPreviewProtocol, Window, any AccountContextProtocol, (QuickPreviewMedia, NSView?)?, Bool) -> Bool
    public let wallpaperSVGImage: (Data, CGSize, (CGImage, CGSize)?, CGFloat, @escaping (CGImage?) -> Void) -> Disposable
    public let wallpaperSVGMetadata: (Data, CGSize, @escaping (Data?) -> Void) -> Disposable
    public let requiresPDFService: (Data, Bool) -> Bool
    public let renderReceivedPDFPreview: (Data, @escaping (NSImage?) -> Void) -> Disposable

    public init(themePreview: @escaping (ColorPalette, Wallpaper, TableBackgroundMode) -> CGImage,
                drawBackground: @escaping (TableBackgroundMode, ColorPalette, Bool, NSRect, CGContext) -> Void,
                topicIcon: @escaping (NSSize, [NSColor], [NSColor], String) -> DrawingContext,
                interactiveSymbolData: @escaping (String, Bool) -> Signal<[(String, Data?, TelegramMediaFile)], NoError> = { _, _ in .complete() },
                savePanel: @escaping (String, String, Window, String?) -> Void = { _, _, _, _ in },
                showSavedPathSuccess: @escaping (String) -> Void = { _ in },
                confirmLockdownCategory: @escaping (Window, LockdownMode.Category, LockdownMode.Scope, String, String, String, String, Bool, @escaping (Bool) -> Void) -> Void = { _, _, _, _, _, _, _, _, completion in completion(false) },
                alert: @escaping (Window, String) -> Void = { _, _ in },
                fetchArchiveMediaResource: @escaping (LocalFileArchiveMediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> = { _ in .complete() },
                interactivelyFetched: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, AnyMediaReference, MediaResourceReference, IndexSet, MediaResourceStatsCategory, Bool) -> Signal<Void, NoError> = { _, _, _, _, _, _, _, _ in .complete() },
                cancelInteractiveFetches: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Void = { _, _, _, _ in },
                toggleInteractiveFetchPaused: @escaping (any AccountContextProtocol, String, Bool) -> Void = { _, _, _ in },
                fetchStatus: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Signal<MediaResourceStatus, NoError> = { _, _, _, _ in .single(.Local) },
                presentStickerPreview: @escaping (ModalPreviewProtocol, Window, any AccountContextProtocol, (QuickPreviewMedia, NSView?)?, Bool) -> Bool = { _, _, _, _, _ in false },
                wallpaperSVGImage: @escaping (Data, CGSize, (CGImage, CGSize)?, CGFloat, @escaping (CGImage?) -> Void) -> Disposable = { _, _, _, _, completion in completion(nil); return EmptyDisposable },
                wallpaperSVGMetadata: @escaping (Data, CGSize, @escaping (Data?) -> Void) -> Disposable = { _, _, completion in completion(nil); return EmptyDisposable },
                requiresPDFService: @escaping (Data, Bool) -> Bool = { _, _ in false },
                renderReceivedPDFPreview: @escaping (Data, @escaping (NSImage?) -> Void) -> Disposable = { _, completion in completion(nil); return EmptyDisposable }) {
        self.themePreview = themePreview
        self.drawBackground = drawBackground
        self.topicIcon = topicIcon
        self.interactiveSymbolData = interactiveSymbolData
        self.savePanel = savePanel
        self.showSavedPathSuccess = showSavedPathSuccess
        self.confirmLockdownCategory = confirmLockdownCategory
        self.alert = alert
        self.fetchArchiveMediaResource = fetchArchiveMediaResource
        self.interactivelyFetched = interactivelyFetched
        self.cancelInteractiveFetches = cancelInteractiveFetches
        self.toggleInteractiveFetchPaused = toggleInteractiveFetchPaused
        self.fetchStatus = fetchStatus
        self.presentStickerPreview = presentStickerPreview
        self.wallpaperSVGImage = wallpaperSVGImage
        self.wallpaperSVGMetadata = wallpaperSVGMetadata
        self.requiresPDFService = requiresPDFService
        self.renderReceivedPDFPreview = renderReceivedPDFPreview
    }

    public init(themePreview: @escaping (ColorPalette, Wallpaper, TableBackgroundMode) -> CGImage,
                drawBackground: @escaping (TableBackgroundMode, ColorPalette, Bool, NSRect, CGContext) -> Void,
                topicIcon: @escaping (NSSize, [NSColor], [NSColor], String) -> DrawingContext,
                diceCache: @escaping () -> Any?) {
        self.init(themePreview: themePreview, drawBackground: drawBackground, topicIcon: topicIcon)
    }

    private static var installed: MediaRenderHooks?

    public static var shared: MediaRenderHooks {
        guard let hooks = installed else {
            fatalError("MediaRenderHooks.install must be called before the media pipeline is used")
        }
        return hooks
    }

    public static func install(_ hooks: MediaRenderHooks) {
        installed = hooks
        WallpaperMediaHooks.install(WallpaperMediaHooks(
            themePreview: hooks.themePreview,
            drawBackground: hooks.drawBackground,
            wallpaperSVGMetadata: hooks.wallpaperSVGMetadata
        ))
        LockdownChatAuthHooks.install(LockdownChatAuthHooks(
            confirmCategory: hooks.confirmLockdownCategory
        ))
        MediaFetchPolicyHooks.install(MediaFetchPolicyHooks(
            confirmLockdownCategory: hooks.confirmLockdownCategory,
            alert: hooks.alert,
            interactivelyFetched: hooks.interactivelyFetched,
            cancelInteractiveFetches: hooks.cancelInteractiveFetches,
            toggleInteractiveFetchPaused: hooks.toggleInteractiveFetchPaused,
            fetchStatus: hooks.fetchStatus
        ))
        MediaFileSavingHooks.install(MediaFileSavingHooks(
            savePanel: hooks.savePanel,
            showSavedPathSuccess: hooks.showSavedPathSuccess
        ))
        StickerPreviewHooks.install(StickerPreviewHooks(
            presentStickerPreview: hooks.presentStickerPreview
        ))
    }
}
