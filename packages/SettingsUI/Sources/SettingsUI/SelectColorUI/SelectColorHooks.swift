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

public struct SelectColorHooks {
    public let makeChatPreviewItem: (NSSize, SelectColorChatPreviewContext, Message, TelegramPresentationTheme) -> HostedRowItem
    public let makeSelectColorPreviewContext: (any AccountContextProtocol, ChatLocation, Bool, Bool, Bool) -> SelectColorChatPreviewContext
    public let makeGiftCards: (any AccountContextProtocol, LoomImageSource?) -> any SelectColorGiftCards
    public var allowsGiftResaleListing: (StarGift.UniqueGift) -> Bool = { _ in false }
    public var restrictGiftResaleToStars: () -> Bool = { true }
    public var giftResellAmount: (StarGift.UniqueGift) -> CurrencyAmount? = { _ in nil }
    public var giftHasResellStars: (StarGift.UniqueGift, any AccountContextProtocol) -> Bool = { _, _ in false }
    public var makeBuyGiftHeader: (StarGift.UniqueGift, EnginePeer, any AccountContextProtocol, Bool, CurrencyAmount.Currency) -> ModalAlertData.LoomRegion? = { _, _, _, _, _ in nil }
    public var profileGiftImage: (PeerEmojiStatus, CGPoint, CGFloat, CGFloat, CGPoint) -> String? = { _, _, _, _, _ in nil }

    public init(
        makeChatPreviewItem: @escaping (NSSize, SelectColorChatPreviewContext, Message, TelegramPresentationTheme) -> HostedRowItem,
        makeSelectColorPreviewContext: @escaping (any AccountContextProtocol, ChatLocation, Bool, Bool, Bool) -> SelectColorChatPreviewContext,
        makeGiftCards: @escaping (any AccountContextProtocol, LoomImageSource?) -> any SelectColorGiftCards
    ) {
        self.makeChatPreviewItem = makeChatPreviewItem
        self.makeSelectColorPreviewContext = makeSelectColorPreviewContext
        self.makeGiftCards = makeGiftCards
    }

    public static var shared: SelectColorHooks!
}
