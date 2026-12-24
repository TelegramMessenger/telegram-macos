import Foundation
import HostedRows
import InAppSettings
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import InputDataUI

public protocol SelectColorGiftCards: AnyObject {
    var layers: LoomHostedLayerFactory { get }
    var images: LoomImageSource { get }
    func reset()
    func uniqueRecord(_ unique: StarGift.UniqueGift, showNumber: Bool, key: String) -> Value
}

public protocol SelectColorChatPreviewContext: AnyObject {
    var getGradientOffsetRect: () -> NSRect { get set }
}

private final class SelectColorPlaceholderChatPreviewContext: SelectColorChatPreviewContext {
    var getGradientOffsetRect: () -> NSRect = { .zero }
}

private final class SelectColorPlaceholderGiftCards: SelectColorGiftCards {
    let layers: LoomHostedLayerFactory = { _ in nil }
    let images: LoomImageSource
    init(fallback: LoomImageSource?) { self.images = fallback ?? LoomImagePipeline() }
    func reset() {}
    func uniqueRecord(_ unique: StarGift.UniqueGift, showNumber: Bool, key: String) -> Value { .null }
}

public struct SelectColorHooks {
    public let makeChatPreviewItem: (NSSize, SelectColorChatPreviewContext, Message, TelegramPresentationTheme) -> HostedRowItem
    public let makeSelectColorPreviewContext: (any AccountContextProtocol, ChatLocation, Bool, Bool, Bool) -> SelectColorChatPreviewContext
    public var makeGiftCards: (any AccountContextProtocol, LoomImageSource?) -> any SelectColorGiftCards = { _, fallback in
        SelectColorPlaceholderGiftCards(fallback: fallback)
    }
    public var allowsGiftResaleListing: (StarGift.UniqueGift) -> Bool = { _ in false }
    public var restrictGiftResaleToStars: () -> Bool = { true }
    public var giftResellAmount: (StarGift.UniqueGift) -> CurrencyAmount? = { _ in nil }
    public var giftHasResellStars: (StarGift.UniqueGift, any AccountContextProtocol) -> Bool = { _, _ in false }
    public var makeBuyGiftHeader: (StarGift.UniqueGift, EnginePeer, any AccountContextProtocol, Bool, CurrencyAmount.Currency) -> ModalAlertData.LoomRegion? = { _, _, _, _, _ in nil }
    public var profileGiftImage: (PeerEmojiStatus, CGPoint, CGFloat, CGFloat, CGPoint) -> String? = { _, _, _, _, _ in nil }

    public init(
        makeChatPreviewItem: @escaping (NSSize, SelectColorChatPreviewContext, Message, TelegramPresentationTheme) -> HostedRowItem,
        makeSelectColorPreviewContext: @escaping (any AccountContextProtocol, ChatLocation, Bool, Bool, Bool) -> SelectColorChatPreviewContext
    ) {
        self.makeChatPreviewItem = makeChatPreviewItem
        self.makeSelectColorPreviewContext = makeSelectColorPreviewContext
    }

    private static var _shared: SelectColorHooks?

    public static var shared: SelectColorHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("SelectColorHooks.install must be called before select color screens are used")
        return .placeholder
    }

    public static func install(_ hooks: SelectColorHooks) {
        assert(Thread.isMainThread, "SelectColorHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = SelectColorHooks(
        makeChatPreviewItem: { initialSize, _, _, _ in
            HostedRowItem(initialSize, stableId: UInt32.random(in: .min ... .max))
        },
        makeSelectColorPreviewContext: { _, _, _, _, _ in
            SelectColorPlaceholderChatPreviewContext()
        }
    )
}
