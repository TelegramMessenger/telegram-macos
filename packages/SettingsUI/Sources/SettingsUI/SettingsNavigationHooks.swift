import TelegramCore

public enum SettingsPremiumSource: String {
    case settings
    case business
    case businessStandalone
    case translations
    case messagePrivacy
    case lastSeen
}

public struct SettingsCachedInstantPage {
    public let webPage: TelegramMediaWebpage
    public let timestamp: Int32
    public init(webPage: TelegramMediaWebpage, timestamp: Int32) {
        self.webPage = webPage
        self.timestamp = timestamp
    }
}

public enum SettingsStarsCurrency {
    case stars
    case ton
}
