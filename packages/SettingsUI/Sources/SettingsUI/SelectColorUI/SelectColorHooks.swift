import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramCore

public protocol SelectColorGiftCards: AnyObject {
    var layers: LoomHostedLayerFactory { get }
    var images: LoomImageSource { get }
    func reset()
    func uniqueRecord(_ unique: StarGift.UniqueGift, showNumber: Bool, key: String) -> Value
}

public enum SelectColorHooks {
    public typealias BuyGiftHeader = (StarGift.UniqueGift, EnginePeer, any AccountContextProtocol, Bool, CurrencyAmount.Currency) -> ModalAlertData.LoomRegion

    public static var makeGiftCards: ((any AccountContextProtocol, LoomImageSource?) -> any SelectColorGiftCards)!
    public static var makeBuyGiftHeader: BuyGiftHeader!
}
