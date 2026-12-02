import Foundation
import Localization

enum L {
    enum tonAmountFormat {
        static func gram(_ p1: String) -> String { Localization.translate(key: "TonAmountFormat.Gram", hash: 0x38f3539525e3120d, [p1]) }
        static func grams(_ p1: String) -> String { Localization.translate(key: "TonAmountFormat.Grams", hash: 0xccf0134a1056b9d6, [p1]) }
    }
}
