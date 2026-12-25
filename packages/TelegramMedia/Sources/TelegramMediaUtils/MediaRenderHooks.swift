import Foundation
import LoomCore
import LoomUI
import PlatformServices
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
    public let themePreview: (ColorPalette, Wallpaper, TableBackgroundMode) -> LoomPixelImage
    public let interactiveSymbolData: (String, Bool) -> Signal<[(String, Data?, TelegramMediaFile)], NoError>
    public let savePanel: (String, String, PlatformWindow, String?) -> Void
    public let showSavedPathSuccess: (String) -> Void
    public let activeWindow: () -> PlatformWindow?
    public let confirmLockdownCategory: (PlatformWindow, LockdownMode.Category, LockdownMode.Scope, String, String, String, String, Bool, @escaping (Bool) -> Void) -> Void
    public let alert: (PlatformWindow, String) -> Void
    public let toast: (PlatformWindow, String, String?, (() -> Void)?) -> Void
    public let fetchArchiveMediaResource: (LocalFileArchiveMediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>
    public let interactivelyFetched: (any AccountContextProtocol, MediaFetchCategory, MessageId, AnyMediaReference, MediaResourceReference, IndexSet, MediaResourceStatsCategory, Bool) -> Signal<Void, NoError>
    public let cancelInteractiveFetches: (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Void
    public let toggleInteractiveFetchPaused: (any AccountContextProtocol, String, Bool) -> Void
    public let fetchStatus: (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Signal<MediaResourceStatus, NoError>
    public let presentStickerPreview: (QuickPreviewSource, PlatformWindow, any AccountContextProtocol, QuickPreviewTarget?, Bool) -> Bool
    public let wallpaperSVGImage: (Data, CGSize, (LoomPixelImage, CGSize)?, CGFloat, @escaping (LoomPixelImage?) -> Void) -> Disposable
    public let requiresPDFService: (Data, Bool) -> Bool
    public let renderReceivedPDFPreview: (Data, @escaping (LoomImage?) -> Void) -> Disposable
    public let makeLottieRendererFromData: (Data, Int32?, Int) -> MediaLottieRenderer?

    public init(themePreview: @escaping (ColorPalette, Wallpaper, TableBackgroundMode) -> LoomPixelImage,
                interactiveSymbolData: @escaping (String, Bool) -> Signal<[(String, Data?, TelegramMediaFile)], NoError> = { _, _ in .complete() },
                savePanel: @escaping (String, String, PlatformWindow, String?) -> Void = { _, _, _, _ in },
                showSavedPathSuccess: @escaping (String) -> Void = { _ in },
                activeWindow: @escaping () -> PlatformWindow? = { nil },
                confirmLockdownCategory: @escaping (PlatformWindow, LockdownMode.Category, LockdownMode.Scope, String, String, String, String, Bool, @escaping (Bool) -> Void) -> Void = { _, _, _, _, _, _, _, _, completion in completion(false) },
                alert: @escaping (PlatformWindow, String) -> Void = { _, _ in },
                toast: @escaping (PlatformWindow, String, String?, (() -> Void)?) -> Void = { _, _, _, _ in },
                fetchArchiveMediaResource: @escaping (LocalFileArchiveMediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> = { _ in .complete() },
                interactivelyFetched: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, AnyMediaReference, MediaResourceReference, IndexSet, MediaResourceStatsCategory, Bool) -> Signal<Void, NoError> = {
                    accountFetchManager(for: $0)?.interactivelyFetched(category: $1.fetchManager, location: .chat($2.peerId), locationKey: .messageId($2), mediaReference: $3, resourceReference: $4, ranges: $5, statsCategory: $6, elevatedPriority: false, userInitiated: $7, priority: .userInitiated) ?? .complete()
                },
                cancelInteractiveFetches: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Void = {
                    accountFetchManager(for: $0)?.cancelInteractiveFetches(category: $1.fetchManager, location: .chat($2.peerId), locationKey: .messageId($2), resource: $3)
                },
                toggleInteractiveFetchPaused: @escaping (any AccountContextProtocol, String, Bool) -> Void = { accountFetchManager(for: $0)?.toggleInteractiveFetchPaused(resourceId: $1, isPaused: $2) },
                fetchStatus: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Signal<MediaResourceStatus, NoError> = {
                    accountFetchManager(for: $0)?.fetchStatus(category: $1.fetchManager, location: .chat($2.peerId), locationKey: .messageId($2), resource: $3) ?? .single(.Local)
                },
                presentStickerPreview: @escaping (QuickPreviewSource, PlatformWindow, any AccountContextProtocol, QuickPreviewTarget?, Bool) -> Bool = { _, _, _, _, _ in false },
                wallpaperSVGImage: @escaping (Data, CGSize, (LoomPixelImage, CGSize)?, CGFloat, @escaping (LoomPixelImage?) -> Void) -> Disposable = { _, _, _, _, completion in completion(nil); return EmptyDisposable },
                requiresPDFService: @escaping (Data, Bool) -> Bool = { _, _ in false },
                renderReceivedPDFPreview: @escaping (Data, @escaping (LoomImage?) -> Void) -> Disposable = { _, completion in completion(nil); return EmptyDisposable },
                makeLottieRendererFromData: @escaping (Data, Int32?, Int) -> MediaLottieRenderer? = { _, _, _ in nil }) {
        self.themePreview = themePreview
        self.interactiveSymbolData = interactiveSymbolData
        self.savePanel = savePanel
        self.showSavedPathSuccess = showSavedPathSuccess
        self.activeWindow = activeWindow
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
        MediaFileSavingHooks.install(MediaFileSavingHooks(savePanel: hooks.savePanel, showSavedPathSuccess: hooks.showSavedPathSuccess, activeWindow: hooks.activeWindow))
        StickerPreviewHooks.install(StickerPreviewHooks(presentStickerPreview: hooks.presentStickerPreview))
    }
}

public extension MediaFetchCategory {
    var fetchManager: FetchManagerCategory {
        switch self {
        case .image: .image
        case .file: .file
        case .voice: .voice
        case .animation: .animation
        }
    }
}
