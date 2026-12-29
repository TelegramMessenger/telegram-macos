import Foundation
import Strings
import TelegramRust

let emojiReplacements: [String: String] = {
    guard let url = Bundle.module.url(forResource: "Shortcuts", withExtension: "json"),
          var dictionary = try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: url)) else {
        assertionFailure("Missing emoji shortcuts")
        return [:]
    }
    for hour in 1 ... 12 {
        dictionary[":clock\(hour):"] = UnicodeScalar(0x1F54F + hour).map(String.init)
        dictionary[":clock\(hour)30:"] = UnicodeScalar(0x1F55B + hour).map(String.init)
    }
    for flag in EmojiOrdering.split(EmojiOrderingTable.categories[EmojiCategory.flags.rawValue]) {
        let letters = flag.unicodeScalars.compactMap { UInt8(exactly: $0.value &- 0x1F185) }
        if letters.count == 2 { dictionary[":flag_\(String(decoding: letters, as: UTF8.self)):"] = flag }
    }
    return dictionary
}()

private func putU64(_ value: UInt64, _ out: inout [UInt8]) { for s in stride(from: 0, to: 64, by: 8) { out.append(UInt8(truncatingIfNeeded: value >> s)) } }
private func putStr(_ value: String, _ out: inout [UInt8]) { putU64(UInt64(value.utf8.count), &out); out.append(contentsOf: value.utf8) }

public func emojiForShortcut(named name: String) -> String? { emojiReplacements[":\(name):"] }
public let emojiShortcutsHandle: UInt64 = {
    var input: [UInt8] = []
    input.reserveCapacity(emojiReplacements.count * 32)
    putU64(UInt64(emojiReplacements.count), &input)
    for (alias, emoji) in emojiReplacements { putStr(alias, &input); putStr(emoji, &input) }
    return telegram_draft_shortcuts(0, input, input.count).object ?? 0
}()
