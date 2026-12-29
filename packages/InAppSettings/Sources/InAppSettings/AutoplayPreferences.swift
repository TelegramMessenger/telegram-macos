import SwiftSignalKit
import TelegramCore

public struct AutoplayMediaPreferences: Codable, SettingsRecord, Equatable {
    public var gifs: Bool
    public var videos: Bool
    public var soundOnHover: Bool
    public var preloadVideos: Bool
    public var loopAnimatedStickers: Bool
    
    public static let defaultSettings = AutoplayMediaPreferences(gifs: true, videos: true, soundOnHover: true, preloadVideos: true, loopAnimatedStickers: true)
}

extension AutoplayMediaPreferences {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.gifs = try container.decode(Int32.self, forKey: "g") == 1
        self.videos = try container.decode(Int32.self, forKey: "v") == 1
        self.soundOnHover = try container.decode(Int32.self, forKey: "soh") == 1
        self.preloadVideos = try container.decode(Int32.self, forKey: "pv") == 1
        self.loopAnimatedStickers = try container.decode(Int32.self, forKey: "las") == 1
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(Int32(self.gifs ? 1 : 0), forKey: "g")
        try container.encode(Int32(self.videos ? 1 : 0), forKey: "v")
        try container.encode(Int32(self.soundOnHover ? 1 : 0), forKey: "soh")
        try container.encode(Int32(self.preloadVideos ? 1 : 0), forKey: "pv")
        try container.encode(Int32(self.loopAnimatedStickers ? 1 : 0), forKey: "las")
    }
}

public func updateAutoplayMediaSettingsInteractively(engine: TelegramEngine, _ f: @escaping (AutoplayMediaPreferences) -> AutoplayMediaPreferences) -> Signal<Void, NoError> {
    return engine.preferences.update(id: ApplicationSpecificPreferencesKeys.autoplayMedia) { EnginePreferencesEntry(f($0?.get(AutoplayMediaPreferences.self) ?? .defaultSettings)) }
    |> map { _ -> Void in } |> then(.single(()))
}

public func autoplayMediaSettings(engine: TelegramEngine) -> Signal<AutoplayMediaPreferences, NoError> {
    return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.autoplayMedia))
    |> map { $0?.get(AutoplayMediaPreferences.self) ?? AutoplayMediaPreferences.defaultSettings }
}
