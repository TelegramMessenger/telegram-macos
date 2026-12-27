import Foundation
import TelegramRust

enum CodeHighlightLanguages {
    static let supported: Set<String> = {
        guard let bytes = telegram_code_highlight_languages(0, [], 0).bytes else { return [] }
        return Set(String(decoding: bytes, as: UTF8.self).split(separator: "\n").map(String.init))
    }()
}
