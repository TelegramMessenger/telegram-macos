import ModalAlerts
import TelegramCore

enum StarGiftAttributesFooter {
    static func footer(gift: StarGift.UniqueGift, includeValue: Bool = true) -> ModalAlertData.Footer {
        ModalAlertData.Footer.table(id: "footer", rows: transferAttributeRows(gift: gift, includeValue: includeValue))
    }
}
