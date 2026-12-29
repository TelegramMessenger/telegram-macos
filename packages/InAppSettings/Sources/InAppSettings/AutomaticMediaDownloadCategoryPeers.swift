import PlatformServices
import SwiftSignalKit
import TelegramCore

public struct AutomaticMediaDownloadCategoryPeers: Codable, SettingsRecord, Equatable {
    public var privateChats: Bool
    public var groupChats: Bool
    public var channels: Bool
    public var fileSize: Int32?
}

extension AutomaticMediaDownloadCategoryPeers {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.privateChats = try container.decode(Int32.self, forKey: "pc") != 0
        self.groupChats = try container.decode(Int32.self, forKey: "g") != 0
        self.channels = try container.decode(Int32.self, forKey: "c") != 0
        self.fileSize = try container.decodeIfPresent(Int32.self, forKey: "fs")

    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(Int32(self.privateChats ? 1 : 0), forKey: "pc")
        try container.encode(Int32(self.groupChats ? 1 : 0), forKey: "g")
        try container.encode(Int32(self.channels ? 1 : 0), forKey: "c")
        if let fileSize = self.fileSize {
            try container.encode(fileSize, forKey: "fs")
        } else {
            try container.encodeNil(forKey: "fs")
        }
    }
}

public struct AutomaticMediaDownloadCategories: Codable, SettingsRecord, Equatable {
    public var photo: AutomaticMediaDownloadCategoryPeers
    public var video: AutomaticMediaDownloadCategoryPeers
    public var files: AutomaticMediaDownloadCategoryPeers

    private enum CodingKeys: String, CodingKey {
        case photo = "p"
        case video = "vd"
        case files = "f"
    }
}

public struct AutomaticMediaDownloadSettings: Codable, SettingsRecord, Equatable {
    public var categories: AutomaticMediaDownloadCategories
    public var automaticDownload: Bool
    public var downloadFolder: String
    public var automaticSaveDownloadedFiles: Bool
    public static let defaultSettings: AutomaticMediaDownloadSettings = {
        let categories = AutomaticMediaDownloadCategories(photo: AutomaticMediaDownloadCategoryPeers(privateChats: true, groupChats: true, channels: true, fileSize: nil), video: AutomaticMediaDownloadCategoryPeers(privateChats: true, groupChats: true, channels: true, fileSize: 10 * 1024 * 1024), files: AutomaticMediaDownloadCategoryPeers(privateChats: false, groupChats: false, channels: false, fileSize: 10 * 1024 * 1024))
        return AutomaticMediaDownloadSettings(categories: categories, automaticDownload: true, downloadFolder: Platform.current.workspace.defaultDownloadDirectory, automaticSaveDownloadedFiles: false)
    }()

    private enum CodingKeys: String, CodingKey {
        case categories = "c"
        case automaticDownload = "a"
        case downloadFolder = "d"
        case automaticSaveDownloadedFiles = "ad"
    }
}

extension AutomaticMediaDownloadSettings {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        categories = try container.decode(AutomaticMediaDownloadCategories.self, forKey: .categories)
        automaticDownload = try container.decode(Bool.self, forKey: .automaticDownload)
        downloadFolder = try container.decodeIfPresent(String.self, forKey: .downloadFolder) ?? Self.defaultSettings.downloadFolder
        automaticSaveDownloadedFiles = try container.decode(Bool.self, forKey: .automaticSaveDownloadedFiles)
    }

    public func withDefaultAutomaticDownload() -> AutomaticMediaDownloadSettings {
        return AutomaticMediaDownloadSettings.defaultSettings.with(\.downloadFolder, self.downloadFolder)
    }
}

public func updateMediaDownloadSettingsInteractively(engine: TelegramEngine, _ f: @escaping (AutomaticMediaDownloadSettings) -> AutomaticMediaDownloadSettings) -> Signal<Void, NoError> {
    return engine.preferences.update(id: ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings) { EnginePreferencesEntry(f($0?.get(AutomaticMediaDownloadSettings.self) ?? .defaultSettings)) } |> map { _ -> Void in } |> then(.single(()))
}

public func automaticDownloadSettings(engine: TelegramEngine) -> Signal<AutomaticMediaDownloadSettings, NoError> {
    return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings)) |> map { $0?.get(AutomaticMediaDownloadSettings.self) ?? AutomaticMediaDownloadSettings.defaultSettings }
}
