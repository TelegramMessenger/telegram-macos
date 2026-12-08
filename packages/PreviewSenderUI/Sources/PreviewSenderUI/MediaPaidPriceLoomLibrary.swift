import LoomCore
import LoomTelegram
import TelegramContext

enum MediaPaidPriceLoomLibrary {
    static func make(context: any AccountContextProtocol, cancelled: (() -> Void)?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.paidPrice])
        libraries.implementSource("paidPrice.maximum") { [weak context] _, _, update in
            guard let context else { return {} }
            let maximum = context.appConfiguration.data?["stars_paid_post_amount_max"] as? Double
            update(maximum.map { .int(Int(Int32($0))) } ?? .null)
            return {}
        }
        libraries.implementAction("paidPrice.cancelled") { _, _ in cancelled?() }
        return libraries
    }
}
