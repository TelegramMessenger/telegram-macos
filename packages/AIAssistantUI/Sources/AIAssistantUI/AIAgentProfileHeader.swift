import TelegramCore
import DiceCache
import SwiftSignalKit

final class AIAgentAvatarPlayback {
    var file: TelegramMediaFile?
    var played = false
    static var animatedEmojies: [String: StickerPackItem] = [:]

    static func normalized(_ emoji: String) -> String {
        return String(String.UnicodeScalarView(emoji.unicodeScalars.filter { $0.value != 0xFE0F && $0.value != 0xFE0E }))
    }

    static func find(_ emoji: String, in stickers: [String: StickerPackItem]) -> StickerPackItem? {
        if let item = stickers[emoji] {
            return item
        }
        let key = normalized(emoji)
        if let item = stickers[key] {
            return item
        }
        return stickers.first(where: { normalized($0.key) == key })?.value
    }

    static func resolve(_ emojis: Set<String>, diceCache: DiceCache) -> Signal<[String: StickerPackItem], NoError> {
        return diceCache.animatedEmojiIndex
        |> filter { !$0.isEmpty }
        |> take(1)
        |> mapToSignal { index -> Signal<[String: StickerPackItem], NoError> in
            var keys: [String: String] = [:]
            for emoji in emojis {
                if let key = matchingKey(emoji, in: index.keys) {
                    keys[emoji] = key
                }
            }
            if keys.isEmpty {
                return .single([:])
            }
            return diceCache.animatedEmojies(for: Set(keys.values), in: index)
            |> map { items -> [String: StickerPackItem] in
                var result: [String: StickerPackItem] = [:]
                for (emoji, key) in keys {
                    if let item = items[key] {
                        result[emoji] = item
                    }
                }
                return result
            }
        }
    }

    private static func matchingKey(_ emoji: String, in keys: Set<String>) -> String? {
        if keys.contains(emoji) {
            return emoji
        }
        let key = normalized(emoji)
        if keys.contains(key) {
            return key
        }
        return keys.first(where: { normalized($0) == key })
    }
}
