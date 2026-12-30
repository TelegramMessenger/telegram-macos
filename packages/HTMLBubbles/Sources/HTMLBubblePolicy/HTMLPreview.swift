import Foundation
import TelegramRust

package struct HTMLPreview {
    package let source: String
    package let plainText: String
    private let flags: UInt8?
    package var isWidget: Bool { (flags ?? 0) & 1 != 0 }
    package var containsBodyTag: Bool { (flags ?? 0) & 2 != 0 }

    package init(_ html: String) {
        source = html
        let result: [UInt8]? = html.isEmpty ? [0] : telegram_html_preview_plain_text(0, html, html.utf8.count).bytes
        flags = result?.last
        plainText = String(decoding: (result ?? []).dropLast(), as: UTF8.self)
    }

    package static func hasMarkup(_ text: String) -> Bool {
        var none: [UInt8] = []
        return telegram_html_preview_has_markup(0, text, min(text.utf8.count, 4 << 20), &none, 0) == TELEGRAM_RUST_DONE
    }

    package func wrap(dark: Bool, outgoing: Bool, activeKeys: [String]) -> String {
        guard flags != nil else { return source }
        if containsBodyTag {
            return source.drop(while: { $0.isWhitespace }).range(of: "<!doctype", options: [.caseInsensitive, .anchored]) == nil ? "<!doctype html>" + source : source
        }
        var classes = [dark ? "lc-dark" : "lc-light", outgoing ? "lc-out" : "lc-in"]
        classes.append(contentsOf: activeKeys.map { "on-\($0)" })
        return "<!doctype html><body class=\"\(classes.joined(separator: " "))\">" + source
    }
}
