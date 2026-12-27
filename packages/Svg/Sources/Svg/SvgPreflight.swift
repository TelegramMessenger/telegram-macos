import Foundation
import TelegramRust

public enum SvgPreflight {
    public static func isAcceptable(_ data: Data, allowsDoctype: Bool = false) -> Bool {
        let bytes = Array(data)
        var none: [UInt8] = []
        return telegram_svg_preflight(allowsDoctype ? 1 : 0, bytes, bytes.count, &none, 0) == TELEGRAM_RUST_DONE
    }
}
