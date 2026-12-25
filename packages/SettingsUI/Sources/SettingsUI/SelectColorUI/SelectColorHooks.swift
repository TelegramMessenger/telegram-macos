import Foundation
import HostedRows
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme

public protocol SelectColorGiftCards: AnyObject {
    var layers: LoomHostedLayerFactory { get }
    var images: LoomImageSource { get }
    func reset()
    func uniqueRecord(_ unique: StarGift.UniqueGift, showNumber: Bool, key: String) -> Value
}

public struct SelectColorHooks {
    public typealias ChatPreviewItem = (CGFloat, any AccountContextProtocol, Message, TelegramPresentationTheme, _ gradient: @escaping () -> CGRect) -> HostedRowItem
    public typealias BuyGiftHeader = (StarGift.UniqueGift, EnginePeer, any AccountContextProtocol, Bool, CurrencyAmount.Currency) -> ModalAlertData.LoomRegion

    let makeChatPreviewItem: ChatPreviewItem
    let makeGiftCards: (any AccountContextProtocol, LoomImageSource?) -> any SelectColorGiftCards
    let restrictGiftResaleToStars: () -> Bool
    let makeBuyGiftHeader: BuyGiftHeader

    public init(
        makeChatPreviewItem: @escaping ChatPreviewItem,
        makeGiftCards: @escaping (any AccountContextProtocol, LoomImageSource?) -> any SelectColorGiftCards,
        restrictGiftResaleToStars: @escaping () -> Bool,
        makeBuyGiftHeader: @escaping BuyGiftHeader
    ) {
        self.makeChatPreviewItem = makeChatPreviewItem
        self.makeGiftCards = makeGiftCards
        self.restrictGiftResaleToStars = restrictGiftResaleToStars
        self.makeBuyGiftHeader = makeBuyGiftHeader
    }

    private static var value: SelectColorHooks?

    static var shared: SelectColorHooks {
        guard let value else { preconditionFailure("SelectColorHooks not installed") }
        return value
    }

    public static func install(_ hooks: SelectColorHooks) { value = hooks }
}
