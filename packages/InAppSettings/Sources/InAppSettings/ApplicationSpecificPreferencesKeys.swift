import Postbox
import SwiftSignalKit
import TelegramCore

private enum ApplicationSpecificPreferencesKeyValues: Int32 {
    case inAppNotificationSettings
    case baseAppSettings
    case additionalSettings = 15
    case themeSettings = 22
    case readArticles = 25
    case autoNight = 26
    case stickerSettings = 29
    case launchSettings = 30
    case automaticMediaDownloadSettings = 31
    case autoplayMedia = 32
    case voiceCallSettings = 34
    case walletPasscodeTimeout = 37
    case passcodeSettings = 38
    case appConfiguration = 39
    case chatListSettings = 47
    case voipDerivedState = 49
    case instantViewAppearance = 50
    case recentEmoji = 52
    case downloadedPaths = 53
    case someSettings = 54
    case dockSettings = 55
    case unsentEdits = 56
}

public struct ApplicationSpecificPreferencesKeys {
    public static let automaticMediaDownloadSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.automaticMediaDownloadSettings.rawValue)
    public static let recentEmoji = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.recentEmoji.rawValue)
    public static let instantViewAppearance = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.instantViewAppearance.rawValue)
    public static let stickerSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.stickerSettings.rawValue)
    public static let launchSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.launchSettings.rawValue)
    public static let autoplayMedia = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.autoplayMedia.rawValue)
    public static let downloadedPaths = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.downloadedPaths.rawValue)
    public static let chatListSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.chatListSettings.rawValue)
    public static let voipDerivedState = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.voipDerivedState.rawValue)
    public static let unsentEdits = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.unsentEdits.rawValue)
    public static let someSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.someSettings.rawValue)
}

public struct ApplicationSharedPreferencesKeys {
    public static let baseAppSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.baseAppSettings.rawValue)
    public static let inAppNotificationSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.inAppNotificationSettings.rawValue)
    public static let themeSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.themeSettings.rawValue)
    public static let autoNight = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.autoNight.rawValue)
    public static let additionalSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.additionalSettings.rawValue)
    public static let voiceCallSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.voiceCallSettings.rawValue)
    public static let passcodeSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.passcodeSettings.rawValue)
    public static let appConfiguration = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.appConfiguration.rawValue)
    public static let dockSettings = applicationSpecificPreferencesKey(ApplicationSpecificPreferencesKeyValues.dockSettings.rawValue)
}

func readObservedSetting<View, Setting: Decodable>(_ signal: Signal<View, NoError>, key: ValueBoxKey, default initial: @autoclosure @escaping () -> Setting, entries: @escaping (View) -> [ValueBoxKey: PreferencesEntry]) -> Signal<Setting, NoError> {
    return signal |> map { entries($0)[key]?.get(Setting.self) ?? initial() }
}

public extension Postbox {
    internal func observeSetting<Setting: Decodable>(_ key: ValueBoxKey, default initial: @autoclosure @escaping () -> Setting) -> Signal<Setting, NoError> {
        return readObservedSetting(preferencesView(keys: [key]), key: key, default: initial(), entries: { $0.values })
    }

    func updateSetting<Setting: Codable>(_ key: ValueBoxKey, default initial: @autoclosure @escaping () -> Setting, _ f: @escaping (Setting) -> Setting) -> Signal<Void, NoError> {
        return transaction { transaction in
            transaction.updatePreferencesEntry(key: key) { PreferencesEntry(f($0?.get(Setting.self) ?? initial())) }
        }
    }
}

public extension AccountManager {
    internal func observeSetting<Setting: Decodable>(_ key: ValueBoxKey, default initial: @autoclosure @escaping () -> Setting) -> Signal<Setting, NoError> {
        return readObservedSetting(sharedData(keys: [key]), key: key, default: initial(), entries: { $0.entries })
    }

    func updateSetting<Setting: Codable>(_ key: ValueBoxKey, default initial: @autoclosure @escaping () -> Setting, _ f: @escaping (Setting) -> Setting) -> Signal<Void, NoError> {
        return transaction { transaction in
            transaction.updateSharedData(key) { PreferencesEntry(f($0?.get(Setting.self) ?? initial())) }
        }
    }
}

private enum ApplicationSpecificItemCacheCollectionIdValues: Int8 {
    case instantPageStoredState = 0
    case cachedInstantPages = 1
    case pendingInAppPurchaseState = 3
    case storyPostState = 5
    case webAppPermissionsState = 6
    case translationState = 8
    case richTextComposerDraft = 9

}

public struct ApplicationSpecificItemCacheCollectionId {
    public static let instantPageStoredState = applicationSpecificItemCacheCollectionId(ApplicationSpecificItemCacheCollectionIdValues.instantPageStoredState.rawValue)
    public static let cachedInstantPages = applicationSpecificItemCacheCollectionId(ApplicationSpecificItemCacheCollectionIdValues.cachedInstantPages.rawValue)
    public static let translationState = applicationSpecificItemCacheCollectionId(ApplicationSpecificItemCacheCollectionIdValues.translationState.rawValue)
    public static let pendingInAppPurchaseState = applicationSpecificItemCacheCollectionId(ApplicationSpecificItemCacheCollectionIdValues.pendingInAppPurchaseState.rawValue)
    public static let storyPostState = applicationSpecificItemCacheCollectionId(ApplicationSpecificItemCacheCollectionIdValues.storyPostState.rawValue)
    public static let webAppPermissionsState = applicationSpecificItemCacheCollectionId(ApplicationSpecificItemCacheCollectionIdValues.webAppPermissionsState.rawValue)
    public static let richTextComposerDraft = applicationSpecificItemCacheCollectionId(ApplicationSpecificItemCacheCollectionIdValues.richTextComposerDraft.rawValue)

}

public extension ItemCacheEntryId {
    static func key(_ id: Int64) -> ValueBoxKey {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: id)
        return key
    }
}

private enum ApplicationSpecificOrderedItemListCollectionIdValues: Int32 {
    case settingsSearchRecentItems = 0
}

public struct ApplicationSpecificOrderedItemListCollectionId {
    public static let settingsSearchRecentItems = applicationSpecificOrderedItemListCollectionId(ApplicationSpecificOrderedItemListCollectionIdValues.settingsSearchRecentItems.rawValue)
}
