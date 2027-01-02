import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramRust
import Strings

public let diceSymbol: String = "🎲"
public let dartSymbol: String = "🎯"

public struct EmojiSkinModifier : Codable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case emoji = "e"
        case modifier = "m"
    }
    public let emoji: String
    public let modifier: String
    public init(emoji: String, modifier: String) {
        self.emoji = emoji.emojiUnmodified
        self.modifier = modifier
    }
}

private let recentEmojiFont = Platform.current.fonts.typeface(named: nil, size: 26)

private let recentSingleEmojiWidth = recentEmojiFont.width(of: "😀")

public extension String {
    var recentEmojiCandidates: [String] {
        return self.map { String($0) }.filter { $0.hasEmojiPresentation }.map { $0.recentEmojiCanonical }.filter { $0.isRecentEmojiCandidate }
    }
}

private let recentEmojiFormatVersion: Int32 = 1

private func recentEmojiLegacyDisplayed(_ emoji: String, skinModifiers: [EmojiSkinModifier]) -> String {
    var displayed = emoji
    if !emoji.unicodeScalars.contains(where: { $0.properties.isEmojiModifier }) {
        let unmodified = emoji.emojiUnmodified
        if let skin = skinModifiers.first(where: { $0.emoji == unmodified && unmodified.emojiWithSkinModifier($0.modifier).rendersAsSingleEmoji }) {
            displayed = unmodified.emojiWithSkinModifier(skin.modifier)
        }
    }
    return displayed.unicodeScalars.contains("\u{fe0f}") ? displayed : displayed + "\u{fe0f}"
}

func recentEmojiUsing(_ used: [String], in stored: [String]) -> [String] {
    var input: [UInt8] = [98, 0]
    input.append(littleEndian: UInt32(used.count))
    var keys = Set<String>(minimumCapacity: used.count + stored.count)
    func appendKey(_ emoji: String) {
        let key = emoji.unicodeScalars.contains("\u{fe0f}") ? emoji.strippedEmoji : emoji
        input.append(counted: keys.insert(key).memberAfterInsert.utf8)
    }
    for emoji in used {
        input.append(emoji.isRecentEmojiCandidate ? 1 : 0)
        appendKey(emoji)
    }
    for emoji in stored { appendKey(emoji) }
    return orderedRecents(used, stored, input: input)
}

private func orderedRecents<Item>(_ used: [Item], _ stored: [Item], input: [UInt8]) -> [Item] {
    guard let answer = telegram_helper_rules(0, input, input.count).bytes else { preconditionFailure() }
    var reader = TelegramRustReader(answer)
    return (0 ..< answer.count / 4).map { _ in
        guard let i = reader.count() else { preconditionFailure() }
        return i < used.count ? used[i] : stored[i - used.count]
    }
}

private extension String {
    var hasEmojiPresentation: Bool {
        if unicodeScalars.contains("\u{fe0e}") {
            return false
        }
        return unicodeScalars.contains {
            $0 == "\u{fe0f}" || $0 == "\u{20e3}" || $0.properties.isEmojiPresentation || $0.properties.isEmojiModifier
        }
    }

    var recentEmojiCanonical: String {
        var scalars = String.UnicodeScalarView(unicodeScalars.filter { $0 != "\u{fe0e}" && $0 != "\u{fe0f}" })
        while scalars.last == "\u{200d}" {
            scalars.removeLast()
        }
        let normalized = String(scalars).normalizedEmoji
        if scalars.count == 1, unicodeScalars.contains("\u{fe0f}"), !normalized.unicodeScalars.contains("\u{fe0f}") {
            return normalized + "\u{fe0f}"
        }
        return normalized
    }

    var rendersAsSingleEmoji: Bool {
        guard count == 1, containsEmoji else {
            return false
        }
        if glyphCount == 1 {
            return true
        }
        return recentEmojiFont.width(of: self) <= recentSingleEmojiWidth * 1.5
    }

    var isRecentEmojiCandidate: Bool {
        let scalars = unicodeScalars
        guard let first = scalars.first, let last = scalars.last else {
            return false
        }
        let isKeycap = scalars.count > 1 && last == "\u{20e3}" && "0123456789#*".unicodeScalars.contains(first) && scalars.dropFirst().dropLast().allSatisfy { $0 == "\u{fe0f}" }
        let hasEmojiBase = scalars.contains {
            $0.value > 0x7f && $0.properties.isEmoji && !$0.properties.isEmojiModifier
        }
        let hasStrayMark = scalars.contains {
            let category = $0.properties.generalCategory
            let isMark = category == .nonspacingMark || category == .enclosingMark
            return isMark && !$0.properties.isVariationSelector && !(isKeycap && $0 == "\u{20e3}")
        }
        return (hasEmojiBase || isKeycap) && !hasStrayMark && rendersAsSingleEmoji
    }
}

public class RecentUsedEmoji: Codable, ValueEquatable {
    public let emojies: [String]
    public let skinModifiers: [EmojiSkinModifier]
    public let animated: [EngineMedia.Id]
    public init(emojies:[String], animated: [EngineMedia.Id], skinModifiers: [EmojiSkinModifier]) {
        self.emojies = emojies
        self.animated = animated
        self.skinModifiers = skinModifiers
    }

    public static let defaultSettings = RecentUsedEmoji(emojies: ["😂", "😘", "❤️", "😍", "😊", "🤔", "😁", "👍", "☺️", "😔", "😄", "😭", "💋", "😒", "😳", "😜", "🙈", "😉", "😃", "😢", "😝", "😱", "😡", "😏", "😞", "😅", "😚", "🙊", "😌", "😀", "😋", "😆", "🌚", "😐", "😕", "👎", diceSymbol, dartSymbol].map(\.recentEmojiCanonical), animated: [], skinModifiers: [])

    public required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.animated = try container.decode([EngineMedia.Id].self, forKey: "ae")
        let modifiers = try container.decode([EmojiSkinModifier].self, forKey: "sm_new")
        self.skinModifiers = modifiers
        let emojies = try container.decode([String].self, forKey: "e")
        let version = try container.decodeIfPresent(Int32.self, forKey: "v") ?? 0

        let stored = emojies.compactMap { item -> String? in
            let emoji = (version < recentEmojiFormatVersion ? recentEmojiLegacyDisplayed(item, skinModifiers: modifiers) : item).recentEmojiCanonical
            return emoji.isRecentEmojiCandidate ? emoji : nil
        }
        self.emojies = recentEmojiUsing([], in: stored)
    }

    public func removingEmoji(_ emoji: String) -> RecentUsedEmoji {
        let key = emoji.recentEmojiCanonical.strippedEmoji
        return RecentUsedEmoji(emojies: emojies.filter { $0.recentEmojiCanonical.strippedEmoji != key }, animated: animated, skinModifiers: skinModifiers)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(emojies, forKey: "e")
        try container.encode(skinModifiers, forKey: "sm_new")
        try container.encode(animated, forKey: "ae")
        try container.encode(recentEmojiFormatVersion, forKey: "v")
    }

    public func isValueEqual(to rhs: RecentUsedEmoji) -> Bool {
        return emojies == rhs.emojies && skinModifiers == rhs.skinModifiers && animated == rhs.animated
    }
}

public func saveUsedEmoji(_ list:[String], engine: TelegramEngine) -> Signal<Void, NoError> {
    return engine.updateSetting(ApplicationSpecificPreferencesKeys.recentEmoji, default: .defaultSettings) { (value: RecentUsedEmoji) in
        let emojies = recentEmojiUsing(list.map(\.recentEmojiCanonical), in: value.emojies)
        return RecentUsedEmoji(emojies: emojies, animated: value.animated, skinModifiers: value.skinModifiers)
    }
}

public func saveAnimatedUsedEmoji(_ list:[EngineMedia.Id], engine: TelegramEngine) -> Signal<Void, NoError> {
    return engine.updateSetting(ApplicationSpecificPreferencesKeys.recentEmoji, default: .defaultSettings) { (value: RecentUsedEmoji) in
        var input: [UInt8] = [98, 1]
        input.reserveCapacity(2 + (list.count + value.animated.count) * 12)
        for ids in [list, value.animated] {
            for id in ids {
                input.append(littleEndian: id.namespace)
                input.append(littleEndian: id.id)
            }
        }
        let animated = orderedRecents(list, value.animated, input: input)
        return RecentUsedEmoji(emojies: value.emojies, animated: animated, skinModifiers: value.skinModifiers)
    }
}

public func modifySkinEmoji(_ emoji:String, modifier: String?, recentEmoji: String?, engine: TelegramEngine) -> Signal<Void, NoError> {
    return engine.updateSetting(ApplicationSpecificPreferencesKeys.recentEmoji, default: .defaultSettings) { (settings: RecentUsedEmoji) in
        var skinModifiers = settings.skinModifiers.filter { $0.emoji != emoji }
        if let modifier {
            skinModifiers.append(EmojiSkinModifier(emoji: emoji, modifier: modifier))
        }
        var emojies = settings.emojies
        if let recentEmoji = recentEmoji, emojies.contains(where: { $0.strippedEmoji == recentEmoji.recentEmojiCanonical.strippedEmoji }) {
            emojies = recentEmojiUsing([(modifier.map { emoji.emojiWithSkinModifier($0) } ?? emoji).recentEmojiCanonical], in: emojies)
        }
        return RecentUsedEmoji(emojies: emojies, animated: settings.animated, skinModifiers: skinModifiers)
    }
}

public func removeUsedEmoji(_ emoji: String, engine: TelegramEngine) -> Signal<Void, NoError> {
    return engine.updateSetting(ApplicationSpecificPreferencesKeys.recentEmoji, default: .defaultSettings) { (value: RecentUsedEmoji) in value.removingEmoji(emoji) }
}

public func removeAnimatedUsedEmoji(_ id: EngineMedia.Id, engine: TelegramEngine) -> Signal<Void, NoError> {
    return engine.updateSetting(ApplicationSpecificPreferencesKeys.recentEmoji, default: .defaultSettings) { (value: RecentUsedEmoji) in
        return RecentUsedEmoji(emojies: value.emojies, animated: value.animated.filter { $0 != id }, skinModifiers: value.skinModifiers)
    }
}

public func clearUsedEmoji(engine: TelegramEngine) -> Signal<Void, NoError> {
    return engine.updateSetting(ApplicationSpecificPreferencesKeys.recentEmoji, default: .defaultSettings) { (value: RecentUsedEmoji) in
        return RecentUsedEmoji(emojies: [], animated: [], skinModifiers: value.skinModifiers)
    }
}

public func recentUsedEmoji(engine: TelegramEngine) -> Signal<RecentUsedEmoji, NoError> {
    return engine.observeSetting(ApplicationSpecificPreferencesKeys.recentEmoji, default: RecentUsedEmoji.defaultSettings) |> deliverOn(.concurrentDefaultQueue())
}
