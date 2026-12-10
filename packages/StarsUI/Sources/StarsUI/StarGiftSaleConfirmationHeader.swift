import ModalAlerts
import Foundation
import InputDataUI
import Localization
import LoomCore
import LoomUI
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit
import UniqueGiftBackground

enum StarGiftSaleConfirmationHeader {
    static let documentId = "stars.gift.sell_confirmation_header"

    static func header(
        gift: StarGift.UniqueGift,
        owner: EnginePeer,
        context: any AccountContextProtocol,
        source: LoomScreenSource = .bundled(id: documentId, bundle: .module)
    ) -> ModalAlertData.Header {
        let images = GiftTransferHeaderLoomLibrary.images(context: context, peer: nil)
        let backdrop = UniqueGiftBackgroundContent(gift: gift).map { images.backdrop($0, giftCenterY: 30, cornerRadius: 10) } ?? ""
        let state: Value = .record([
            "title": .string(L.starGift.nftConfirmSale),
            "label": .string("\(gift.title) #\(gift.number), \(owner._asPeer().displayTitle)"),
            "backdrop": .string(backdrop),
            "sticker": .string(gift.file != nil ? GiftTransferHeaderLoomLibrary.stickerKey : ""),
            "market": .string(GiftTransferHeaderLoomLibrary.marketKey),
        ])
        let region = ModalAlertData.LoomRegion(
            source: source,
            state: ["header": state],
            height: 120,
            account: context,
            images: images,
            layers: GiftTransferHeaderLoomLibrary.layers(context: context, gift: gift)
        )
        return ModalAlertData.Header(id: "header", loom: region)
    }
}
