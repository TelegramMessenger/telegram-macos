import AppAnalytics
import ChatCore
import ChatHistoryModel
import Foundation
import InputDataUI
import InputView
import InputTextView
import Postbox
import PreviewSenderRules
import TelegramMedia
import SwiftSignalKit
import LoomCore; import PlatformServices
import LoomUI
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils

public struct PreviewSenderPaintRequest {
    public let context: any AccountContextProtocol
    public let url: URL
    public let existingData: OpaqueEditedImageData?
    public let image: LoomPixelImage
    public let analyticsContext: AnalyticsContext
    public let onCancelled: () -> Void
    public let beginExport: () -> Bool
    public let setDisposable: (Disposable?) -> Void
    public let startRendering: (@escaping () -> Void) -> Void
    public let updatePreview: (LoomPixelImage?) -> Void
    public let finishRendering: (Bool) -> Void
    public let applyResult: (URL, OpaqueEditedImageData?) -> Bool
    public let retryEditing: () -> Bool

    public init(
        context: any AccountContextProtocol,
        url: URL,
        existingData: OpaqueEditedImageData?,
        image: LoomPixelImage,
        analyticsContext: AnalyticsContext,
        onCancelled: @escaping () -> Void,
        beginExport: @escaping () -> Bool,
        setDisposable: @escaping (Disposable?) -> Void,
        startRendering: @escaping (@escaping () -> Void) -> Void,
        updatePreview: @escaping (LoomPixelImage?) -> Void,
        finishRendering: @escaping (Bool) -> Void,
        applyResult: @escaping (URL, OpaqueEditedImageData?) -> Bool,
        retryEditing: @escaping () -> Bool
    ) {
        self.context = context
        self.url = url
        self.existingData = existingData
        self.image = image
        self.analyticsContext = analyticsContext
        self.onCancelled = onCancelled
        self.beginExport = beginExport
        self.setDisposable = setDisposable
        self.startRendering = startRendering
        self.updatePreview = updatePreview
        self.finishRendering = finishRendering
        self.applyResult = applyResult
        self.retryEditing = retryEditing
    }
}

public struct PreviewSenderImageEditorHooks {
    public var originalUrl: (OpaqueEditedImageData) -> URL? = { _ in nil }
    public var paint: (PreviewSenderPaintRequest) -> LoomScreenModal? = { _ in nil }
    public var editVideo: (any AccountContextProtocol, URL, Any?, AnalyticsContext, @escaping () -> Void, @escaping (URL, Any?) -> Void) -> LoomScreenModal? = { _, _, _, _, _, _ in nil }

    public init() {}

    private static var _shared: PreviewSenderImageEditorHooks?
    public static var shared: PreviewSenderImageEditorHooks { _shared ?? PreviewSenderImageEditorHooks() }

    public static func install(_ hooks: PreviewSenderImageEditorHooks) {
        assert(Thread.isMainThread, "PreviewSenderImageEditorHooks.install must be called on the main thread")
        _shared = hooks
    }
}

public struct PreviewSenderEmojiSelectedItem: Equatable {
    public typealias Source = ChatEmojiSelection.Source
    public typealias Selection = ChatEmojiSelection.Style

    public let source: Source
    public let type: Selection
    public init(source: Source, type: Selection) {
        self.source = source
        self.type = type
    }
}

public struct PreviewSenderEmojies {
    public let controller: LoomScreenHost
    public let update: (PeerId, @escaping (String, CGRect?) -> Void, @escaping (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, ChatInteraction) -> Void

    public init(controller: LoomScreenHost, update: @escaping (PeerId, @escaping (String, CGRect?) -> Void, @escaping (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, ChatInteraction) -> Void) {
        self.controller = controller
        self.update = update
    }
}

public protocol PreviewSenderAgentGlowHost: AnyObject {
    func finish()
}

public protocol PreviewSenderMediaContentViewHost: AnyObject {
    var view: LoomView { get }
    func update(with media: Media, size: NSSize, parameters: ChatMediaLayoutParameters?)
}

public struct PreviewSenderChatHooks {
    public var makeMediaContentView: (Media, any AccountContextProtocol) -> (any PreviewSenderMediaContentViewHost)? = { _, _ in nil }
    public var mediaContentIdentifier: (Media) -> String = { _ in "" }
    public var makeMessageEffectsPanel: (any AccountContextProtocol, PeerId, [AvailableMessageEffects.MessageEffect], [PreviewSenderEmojiSelectedItem], ChatInterfaceMessageEffect?, TelegramPresentationTheme, String, @escaping () -> Void, @escaping (Int64, NSRect?) -> Void) -> PlatformWindow? = { _, _, _, _, _, _, _, _, _ in nil }
    public var makeAgentGlow: (LoomView, CGRect, CGFloat) -> (any PreviewSenderAgentGlowHost)? = { _, _, _ in nil }

    public init() {}

    private static var _shared: PreviewSenderChatHooks?
    public static var shared: PreviewSenderChatHooks { _shared ?? PreviewSenderChatHooks() }

    public static func install(_ hooks: PreviewSenderChatHooks) {
        assert(Thread.isMainThread, "PreviewSenderChatHooks.install must be called on the main thread")
        _shared = hooks
    }
}

public extension AppAction where Input == TelegramPresentationTheme, Output == PreviewSenderEmojies? {
    static var previewSenderMakeEmojies: Self { .init("previewSender.makeEmojies") }
}
