import LoomUI; import Foundation
import TelegramTheme

struct PeerInfoBalancePart: Equatable {
    enum Currency: String {
        case stars, ton, filledTon

        var icon: LoomImage {
            switch self {
            case .stars: return TelegramThemeHooks.shared.image(.iconStarCurrency)
            case .ton: return TelegramThemeHooks.shared.image(.iconTonCurrency)
            case .filledTon: return TelegramThemeHooks.shared.image(.iconTonBalanceFilled)
            }
        }
    }

    let currency: Currency
    let text: String

    var imageName: String { PeerInfoLoomRowsImages.prefix + "balance:" + currency.rawValue }

    static func managed(ton: String?, stars: String?) -> [Self] {
        [ton.map { Self(currency: .filledTon, text: $0) }, stars.map { Self(currency: .stars, text: $0) }].compactMap { $0 }
    }
}
