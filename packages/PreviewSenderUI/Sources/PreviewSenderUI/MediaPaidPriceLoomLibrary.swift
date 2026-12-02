import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import TGUIKit
import TelegramContext

enum MediaPaidPriceLoomLibrary {
    static func make(context: any AccountContextProtocol, cancelled: (() -> Void)?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.paidPrice])
        libraries.implementSource("paidPrice.maximum") { [weak context] _, _, update in
            guard let context else { return {} }
            update(.int(Int(context.appConfiguration.getGeneralValue("stars_paid_post_amount_max", orElse: 10000))))
            return {}
        }
        libraries.implementAction("paidPrice.cancelled") { _, _ in cancelled?() }
        return libraries
    }
}
