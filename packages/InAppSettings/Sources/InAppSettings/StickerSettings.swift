import SwiftSignalKit
import TelegramCore

public enum EmojiStickerSuggestionMode: Int32 {
    case none
    case all
    case installed
}

public struct StickerSettings: Codable, SettingsRecord, Equatable {
    public var emojiStickerSuggestionMode: EmojiStickerSuggestionMode
    public var trendingClosedOn: Int64?
    public var dynamicPackOrder: Bool
    public static let defaultSettings = StickerSettings(emojiStickerSuggestionMode: .all, trendingClosedOn: nil, dynamicPackOrder: true)
}

extension StickerSettings {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        let emoji = try container.decode(Int32.self, forKey: "emojiStickerSuggestionMode")
        self.emojiStickerSuggestionMode = EmojiStickerSuggestionMode(rawValue: emoji)!
        self.trendingClosedOn = try container.decodeIfPresent(Int64.self, forKey: "t.c.o")
        self.dynamicPackOrder = try container.decodeIfPresent(Bool.self, forKey: "dpo") ?? true
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(emojiStickerSuggestionMode.rawValue, forKey: "emojiStickerSuggestionMode")
        try container.encodeIfPresent(self.trendingClosedOn, forKey: "t.c.o")
        try container.encodeIfPresent(self.dynamicPackOrder, forKey: "dpo")
    }
}

public func updateStickerSettingsInteractively(engine: TelegramEngine, _ f: @escaping (StickerSettings) -> StickerSettings) -> Signal<Void, NoError> {
    return engine.updateSetting(ApplicationSpecificPreferencesKeys.stickerSettings, default: .defaultSettings, f)
}

public func stickerSettings(engine: TelegramEngine) -> Signal<StickerSettings, NoError> {
    return engine.observeSetting(ApplicationSpecificPreferencesKeys.stickerSettings, default: StickerSettings.defaultSettings)
}
