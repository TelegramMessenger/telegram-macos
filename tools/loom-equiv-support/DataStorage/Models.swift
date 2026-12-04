struct AutomaticMediaDownloadCategoryPeers: Equatable {
    var privateChats: Bool
    var groupChats: Bool
    var channels: Bool
    var fileSize: Int32?
}

struct AutomaticMediaDownloadCategories: Equatable {
    var photo: AutomaticMediaDownloadCategoryPeers
    var video: AutomaticMediaDownloadCategoryPeers
    var files: AutomaticMediaDownloadCategoryPeers
}

struct AutomaticMediaDownloadSettings: Equatable {
    var categories: AutomaticMediaDownloadCategories
    var automaticDownload: Bool
    var downloadFolder = "~/Downloads"

    static let defaultSettings: Self = {
        let all = AutomaticMediaDownloadCategoryPeers(privateChats: true, groupChats: true, channels: true)
        return Self(categories: .init(photo: all, video: all, files: all), automaticDownload: true)
    }()
}

struct AutoplayMediaPreferences {
    var gifs = false
    var videos = true
}

struct ProxySettings {
    struct Server {
        enum Connection { case socks5, mtp, web }
        var connection: Connection
    }
    var activeServer: Server?
    var enabled: Bool
}

struct ContentSettingsConfiguration {
    var canAdjustSensitiveContent: Bool
    var sensitiveContentEnabled: Bool
}

struct FeatureNavigationHooks {
    static let shared = Self()
    func fullExportRowTitle() -> String { "Export" }
    func fullExportRowInfo() -> String { "Export info" }
}
