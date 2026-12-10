import TelegramCore
import TelegramContext
import SwiftSignalKit

public extension AppAction where Input == Set<String>, Output == Signal<[String: StickerPackItem], NoError> {
    static var aiAssistantResolveAnimatedEmojies: Self { .init("aiAssistant.resolveAnimatedEmojies") }
}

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

    static func resolve(_ emojis: Set<String>, context: any AccountContextProtocol) -> Signal<[String: StickerPackItem], NoError> {
        return AppActions.perform(.aiAssistantResolveAnimatedEmojies, context, emojis) ?? .single([:])
    }
}
