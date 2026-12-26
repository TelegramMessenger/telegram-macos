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

public enum SelectColorHooks {
    public typealias ChatPreviewItem = (CGFloat, any AccountContextProtocol, Message, TelegramPresentationTheme, _ gradient: @escaping () -> CGRect) -> HostedRowItem
    public typealias BuyGiftHeader = (StarGift.UniqueGift, EnginePeer, any AccountContextProtocol, Bool, CurrencyAmount.Currency) -> ModalAlertData.LoomRegion

    public static var makeChatPreviewItem: ChatPreviewItem!
    public static var makeGiftCards: ((any AccountContextProtocol, LoomImageSource?) -> any SelectColorGiftCards)!
    public static var makeBuyGiftHeader: BuyGiftHeader!
}
