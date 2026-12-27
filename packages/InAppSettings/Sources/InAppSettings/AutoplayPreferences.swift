import Postbox
import SwiftSignalKit
import TelegramCore


public struct AutoplayMediaPreferences: Codable, SettingsRecord, Equatable {
    public var gifs: Bool
    public var videos: Bool
    public var soundOnHover: Bool
    public var preloadVideos: Bool
    public var loopAnimatedStickers: Bool
    
    public static var defaultSettings: AutoplayMediaPreferences {
        return AutoplayMediaPreferences(gifs: true, videos: true, soundOnHover: true, preloadVideos: true, loopAnimatedStickers: true)
    }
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


public func updateAutoplayMediaSettingsInteractively(postbox: Postbox, _ f: @escaping (AutoplayMediaPreferences) -> AutoplayMediaPreferences) -> Signal<Void, NoError> {
    return postbox.updateSetting(ApplicationSpecificPreferencesKeys.autoplayMedia, default: .defaultSettings, f)
}


public func autoplayMediaSettings(postbox: Postbox) -> Signal<AutoplayMediaPreferences, NoError> {
    return postbox.observeSetting(ApplicationSpecificPreferencesKeys.autoplayMedia, default: AutoplayMediaPreferences.defaultSettings)
}
