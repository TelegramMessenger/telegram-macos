import PlatformServices
import Postbox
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
}

extension AutomaticMediaDownloadCategories {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        
        self.photo = try container.decode(AutomaticMediaDownloadCategoryPeers.self, forKey: "p")
        self.video = try container.decode(AutomaticMediaDownloadCategoryPeers.self, forKey: "vd")
        self.files = try container.decode(AutomaticMediaDownloadCategoryPeers.self, forKey: "f")
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(self.photo, forKey: "p")
        try container.encode(self.video, forKey: "vd")
        try container.encode(self.files, forKey: "f")
    }
}

public struct AutomaticMediaDownloadSettings: Codable, SettingsRecord, Equatable {
    public var categories: AutomaticMediaDownloadCategories
    public var automaticDownload: Bool
    public var downloadFolder: String
    public var automaticSaveDownloadedFiles: Bool
    private static let storedDefaultSettings: AutomaticMediaDownloadSettings = {
        let categories = AutomaticMediaDownloadCategories(photo: AutomaticMediaDownloadCategoryPeers(privateChats: true, groupChats: true, channels: true, fileSize: nil), video: AutomaticMediaDownloadCategoryPeers(privateChats: true, groupChats: true, channels: true, fileSize: 10 * 1024 * 1024), files: AutomaticMediaDownloadCategoryPeers(privateChats: false, groupChats: false, channels: false, fileSize: 10 * 1024 * 1024))
        return AutomaticMediaDownloadSettings(categories: categories, automaticDownload: true, downloadFolder: Platform.current.workspace.defaultDownloadDirectory, automaticSaveDownloadedFiles: false)
    }()

    public static var defaultSettings: AutomaticMediaDownloadSettings {
        return storedDefaultSettings
    }
}

extension AutomaticMediaDownloadSettings {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.categories = try container.decode(AutomaticMediaDownloadCategories.self, forKey: "c")
        self.automaticDownload = try container.decode(Bool.self, forKey: "a")
        self.downloadFolder = try container.decodeIfPresent(String.self, forKey: "d") ?? AutomaticMediaDownloadSettings.defaultSettings.downloadFolder
        self.automaticSaveDownloadedFiles = try container.decode(Bool.self, forKey: "ad")
    
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.categories, forKey: "c")
        try container.encode(self.automaticDownload, forKey: "a")
        try container.encode(self.downloadFolder, forKey: "d")
        try container.encode(self.automaticSaveDownloadedFiles, forKey: "ad")
        
    }

    public func withDefaultAutomaticDownload() -> AutomaticMediaDownloadSettings {
        return AutomaticMediaDownloadSettings.defaultSettings.with(\.downloadFolder, self.downloadFolder)
    }
}

public func updateMediaDownloadSettingsInteractively(postbox: Postbox, _ f: @escaping (AutomaticMediaDownloadSettings) -> AutomaticMediaDownloadSettings) -> Signal<Void, NoError> {
    return postbox.updateSetting(ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings, default: .defaultSettings, f)
}

public func automaticDownloadSettings(postbox: Postbox) -> Signal<AutomaticMediaDownloadSettings, NoError> {
    return postbox.observeSetting(ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings, default: AutomaticMediaDownloadSettings.defaultSettings)
}
