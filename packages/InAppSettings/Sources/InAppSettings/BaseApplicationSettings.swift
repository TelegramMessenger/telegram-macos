import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public enum LiteModeKey: String {
    case any
    case emoji_effects
    case emoji
    case blur
    case gif
    case video
    case stickers
    case animations
    case menu_animations
    case liquidGlass
}

public struct LiteMode: Codable, Equatable {
    public static var allKeys: [LiteModeKey] {
        return [.video, .gif, .stickers, .emoji, .emoji_effects, .animations, .blur, .menu_animations]
    }

    public var enabled: Bool
    public var lowBatteryPercent: Int32
    public var keys: [LiteModeKey]
    /// Standalone toggle for the liquid-glass effect. Not part of `keys`
    /// because it has a separate default (`true`) and its UI row is
    /// hidden entirely on systems without `System.liquidGlassAvailable`.
    public var liquidGlassEnabled: Bool

    public static var standart: LiteMode {
        return .init(enabled: false, lowBatteryPercent: 100, keys: LiteMode.allKeys, liquidGlassEnabled: true)
    }

    public func isEnabled(key: LiteModeKey) -> Bool {
        key == .liquidGlass ? liquidGlassEnabled : keys.contains(key)
    }

    public func isLite(_ key: LiteModeKey, batteryLevel: Double?) -> Bool {
        enabled || lowBatteryPercent != 100 && (batteryLevel ?? 100) <= Double(lowBatteryPercent) || !isEnabled(key: key)
    }

    public static var current: () -> (mode: LiteMode, battery: Double?) = { (.standart, nil) }
}

extension LiteMode {
    private enum CodingKeys: CodingKey {
        case enabled, lowBatteryPercent, keys, liquidGlassEnabled
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(lowBatteryPercent, forKey: .lowBatteryPercent)
        try container.encode(keys.map(\.rawValue), forKey: .keys)
        try container.encode(liquidGlassEnabled, forKey: .liquidGlassEnabled)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        lowBatteryPercent = try container.decode(Int32.self, forKey: .lowBatteryPercent)
        keys = try container.decode([String].self, forKey: .keys).compactMap(LiteModeKey.init(rawValue:))
        liquidGlassEnabled = (try? container.decode(Bool.self, forKey: .liquidGlassEnabled)) ?? true
    }
}

public struct BaseApplicationSettings: Codable, SettingsRecord, Equatable {
    public struct TranslatePaywall : Codable, Equatable {
        public var timestamp: Int32
        public var count: Int32
        
        public static func initialize() -> TranslatePaywall {
            return .init(timestamp: Int32(Date().timeIntervalSince1970 - 5), count: 1)
        }
        
        public var show: Bool {
            count >= 3 && Int32(Date().timeIntervalSince1970) > timestamp
        }

        public func increase() -> TranslatePaywall {
            return .init(timestamp: self.timestamp, count: self.count + 1)
        }
    }
    
    public var handleInAppKeys: Bool
    public var sidebar: Bool
    public var showCallsTab: Bool
    public var showContactsTab: Bool
    public var latestArticles: Bool
    public var predictEmoji: Bool
    public var bigEmoji: Bool
    public var statusBar: Bool
    public var translateChats: Bool
    public var doNotTranslate: Set<String>
    public var paywall: TranslatePaywall?
    public var liteMode: LiteMode
    public var highQualityStories: Bool

    public static var defaultSettings: BaseApplicationSettings {
        return BaseApplicationSettings(handleInAppKeys: false, sidebar: true, showCallsTab: true, showContactsTab: true, latestArticles: true, predictEmoji: true, bigEmoji: true, statusBar: true, translateChats: true, doNotTranslate: Set(), paywall: nil, liteMode: .standart, highQualityStories: false)
    }
}

extension BaseApplicationSettings {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        
        self.showCallsTab = try container.decode(Int32.self, forKey: "c") != 0
        self.showContactsTab = (try container.decodeIfPresent(Int32.self, forKey: "ct") ?? 1) != 0
        self.handleInAppKeys = try container.decode(Int32.self, forKey: "h") != 0
        self.sidebar = try container.decode(Int32.self, forKey: "e") != 0
        self.latestArticles = try container.decode(Int32.self, forKey: "la") != 0
        self.predictEmoji = try container.decode(Int32.self, forKey: "pe") != 0
        self.bigEmoji = try container.decode(Int32.self, forKey: "bi") != 0
        self.statusBar = try container.decode(Int32.self, forKey: "sb") != 0
        self.translateChats = try container.decodeIfPresent(Int32.self, forKey: "tc") ?? 1 != 0
        self.doNotTranslate = try container.decodeIfPresent(Set<String>.self, forKey: "dnt2") ?? Set()
        self.paywall = try container.decodeIfPresent(TranslatePaywall.self, forKey: "tp7")
        self.liteMode = try container.decodeIfPresent(LiteMode.self, forKey: "lm5") ?? LiteMode.standart
        self.highQualityStories =  try container.decodeIfPresent(Bool.self, forKey: "hqs") ?? false
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        
        try container.encode(Int32(self.showCallsTab ? 1 : 0), forKey: "c")
        try container.encode(Int32(self.showContactsTab ? 1 : 0), forKey: "ct")
        try container.encode(Int32(self.handleInAppKeys ? 1 : 0), forKey: "h")
        try container.encode(Int32(self.sidebar ? 1 : 0), forKey: "e")
        try container.encode(Int32(self.latestArticles ? 1 : 0), forKey: "la")
        try container.encode(Int32(self.predictEmoji ? 1 : 0), forKey: "pe")
        try container.encode(Int32(self.bigEmoji ? 1 : 0), forKey: "bi")
        try container.encode(Int32(self.statusBar ? 1 : 0), forKey: "sb")
        try container.encode(Int32(self.translateChats ? 1 : 0), forKey: "tc")
        try container.encode(self.doNotTranslate, forKey: "dnt2")
        try container.encode(self.liteMode, forKey: "lm5")
        if let paywall = paywall {
            try container.encode(paywall, forKey: "tp7")
        }
        try container.encode(self.highQualityStories, forKey: "hqs")
    }

    public func updateLiteMode(_ f: (LiteMode) -> LiteMode) -> BaseApplicationSettings { with(\.liteMode, f(liteMode)) }
}


public func baseAppSettings(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<BaseApplicationSettings, NoError> {
    return accountManager.observeSetting(ApplicationSharedPreferencesKeys.baseAppSettings, default: BaseApplicationSettings.defaultSettings)
}

public func updateBaseAppSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (BaseApplicationSettings) -> BaseApplicationSettings) -> Signal<Void, NoError> {
    return accountManager.updateSetting(ApplicationSharedPreferencesKeys.baseAppSettings, default: .defaultSettings, f)
}
