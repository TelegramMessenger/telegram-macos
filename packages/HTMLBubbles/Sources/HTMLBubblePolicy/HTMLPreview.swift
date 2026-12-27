import Foundation
import TelegramRust

package struct HTMLPreview {
    private static let maximumBytes = 4 << 20
    private let bytes: [UInt8]

    package init(_ html: String) {
        bytes = Array(html.utf8.prefix(Self.maximumBytes))
    }

    package var hasMarkup: Bool {
        var none: [UInt8] = []
        return telegram_html_preview_has_markup(0, bytes, bytes.count, &none, 0) == TELEGRAM_RUST_DONE
    }

    package var isWidget: Bool {
        var none: [UInt8] = []
        return telegram_html_preview_is_widget(0, bytes, bytes.count, &none, 0) == TELEGRAM_RUST_DONE
    }

    package var plainText: String {
        guard let decoded = telegram_html_preview_plain_text(0, bytes, bytes.count).bytes else { return "" }
        return String(decoding: decoded, as: UTF8.self)
    }
}
