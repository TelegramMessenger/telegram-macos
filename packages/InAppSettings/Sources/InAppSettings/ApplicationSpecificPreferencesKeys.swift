import Postbox
import SwiftSignalKit
import TelegramCore

public struct ApplicationSpecificPreferencesKeys {
    public static let stickerSettings = applicationSpecificPreferencesKey(29)
    public static let launchSettings = applicationSpecificPreferencesKey(30)
    public static let automaticMediaDownloadSettings = applicationSpecificPreferencesKey(31)
    public static let autoplayMedia = applicationSpecificPreferencesKey(32)
    public static let chatListSettings = applicationSpecificPreferencesKey(47)
    public static let instantViewAppearance = applicationSpecificPreferencesKey(50)
    public static let recentEmoji = applicationSpecificPreferencesKey(52)
    public static let downloadedPaths = applicationSpecificPreferencesKey(53)
    public static let someSettings = applicationSpecificPreferencesKey(54)
    public static let unsentEdits = applicationSpecificPreferencesKey(56)
}

public struct ApplicationSharedPreferencesKeys {
    public static let inAppNotificationSettings = applicationSpecificPreferencesKey(0)
    public static let baseAppSettings = applicationSpecificPreferencesKey(1)
    public static let additionalSettings = applicationSpecificPreferencesKey(15)
    public static let themeSettings = applicationSpecificPreferencesKey(22)
    public static let autoNight = applicationSpecificPreferencesKey(26)
    public static let voiceCallSettings = applicationSpecificPreferencesKey(34)
    public static let passcodeSettings = applicationSpecificPreferencesKey(38)
    public static let appConfiguration = applicationSpecificPreferencesKey(39)
    public static let dockSettings = applicationSpecificPreferencesKey(55)
}

func readObservedSetting<View, Setting: Decodable>(_ signal: Signal<View, NoError>, key: ValueBoxKey, default initial: @autoclosure @escaping () -> Setting, entries: @escaping (View) -> [ValueBoxKey: PreferencesEntry]) -> Signal<Setting, NoError> {
    return signal |> map { entries($0)[key]?.get(Setting.self) ?? initial() }
}

public extension TelegramEngine {
    internal func observeSetting<Setting: Decodable>(_ key: ValueBoxKey, default initial: @autoclosure @escaping () -> Setting) -> Signal<Setting, NoError> {
        return data.subscribe(EngineData.Item.Configuration.ApplicationSpecificPreference(key: key)) |> map { $0?.get(Setting.self) ?? initial() }
    }

    func updateSetting<Setting: Codable>(_ key: ValueBoxKey, default initial: @autoclosure @escaping () -> Setting, _ f: @escaping (Setting) -> Setting) -> Signal<Void, NoError> {
        return preferences.update(id: key) { EnginePreferencesEntry(f($0?.get(Setting.self) ?? initial())) } |> map { _ -> Void in } |> then(.single(()))
    }
}

public extension Postbox {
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

public struct ApplicationSpecificItemCacheCollectionId {
    public static let instantPageStoredState = applicationSpecificItemCacheCollectionId(0)
    public static let cachedInstantPages = applicationSpecificItemCacheCollectionId(1)
    public static let pendingInAppPurchaseState = applicationSpecificItemCacheCollectionId(3)
    public static let storyPostState = applicationSpecificItemCacheCollectionId(5)
    public static let webAppPermissionsState = applicationSpecificItemCacheCollectionId(6)
    public static let translationState = applicationSpecificItemCacheCollectionId(8)
    public static let richTextComposerDraft = applicationSpecificItemCacheCollectionId(9)
}

public extension ItemCacheEntryId {
    static func key(_ id: Int64) -> ValueBoxKey {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: id)
        return key
    }
}

public struct ApplicationSpecificOrderedItemListCollectionId {
    public static let settingsSearchRecentItems = applicationSpecificOrderedItemListCollectionId(0)
}
