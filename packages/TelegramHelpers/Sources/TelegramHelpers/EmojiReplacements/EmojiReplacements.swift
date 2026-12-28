import Foundation
import Strings
import TelegramRust

let emojiReplacements: [String: String] = {
    guard let url = Bundle.module.url(forResource: "Shortcuts", withExtension: "json"),
          let data = try? Data(contentsOf: url),
          var dictionary = try? JSONDecoder().decode([String: String].self, from: data) else {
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

public let emojiShortcutsHandle: UInt64 = {
    var input: [UInt8] = []
    input.reserveCapacity(emojiReplacements.count * 32)
    putU64(UInt64(emojiReplacements.count), &input)
    for (alias, emoji) in emojiReplacements { putStr(alias, &input); putStr(emoji, &input) }
    return telegram_draft_shortcuts(0, input, input.count).object ?? 0
}()

public extension String {
    func emojiShortcutReplacements(skipping literalRanges: [NSRange]) -> [(range: NSRange, emoji: String)] {
        var input: [UInt8] = []
        input.reserveCapacity(16 + utf8.count + literalRanges.count * 16)
        putStr(self, &input); putU64(UInt64(literalRanges.count), &input)
        for range in literalRanges { putU64(UInt64(max(0, range.location)), &input); putU64(UInt64(max(0, NSMaxRange(range))), &input) }
        guard let bytes = telegram_draft_find_shortcuts(emojiShortcutsHandle, input, input.count).bytes else { return [] }
        var i = 0
        func nextInt() -> Int? {
            guard bytes.count - i >= 8 else { return nil }
            let v = (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[i + $1]) << ($1 * 8) }; i += 8; return Int(exactly: v)
        }
        guard let count = nextInt() else { return [] }
        var result: [(range: NSRange, emoji: String)] = []; result.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let lo = nextInt(), let hi = nextInt(), let len = nextInt(), len >= 0, len <= bytes.count - i else { return [] }
            result.append((NSRange(location: lo, length: max(0, hi - lo)), String(decoding: bytes[i ..< i + len], as: UTF8.self))); i += len
        }
        return i == bytes.count ? result : []
    }
}
