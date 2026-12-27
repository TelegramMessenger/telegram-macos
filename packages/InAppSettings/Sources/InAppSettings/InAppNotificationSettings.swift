import Postbox
import SwiftSignalKit
import TelegramCore


public enum TotalUnreadCountDisplayStyle: Int32 {
    case filtered = 0
    case raw = 1
    
    var category: ChatListTotalUnreadStateCategory {
        switch self {
        case .filtered:
            return .filtered
        case .raw:
            return .raw
        }
    }
}

public enum TotalUnreadCountDisplayCategory: Int32 {
    case chats = 0
    case messages = 1
    
    var statsType: ChatListTotalUnreadStateStats {
        switch self {
        case .chats:
            return .chats
        case .messages:
            return .messages
        }
    }
}



private enum PeerMessageSoundValue: Int32 {
    case none
    case bundledModern
    case bundledClassic
    case `default`
    case cloud
}

final class PeerMessageSoundNativeCodable : Codable {
    
    let value: PeerMessageSound
    init(_ value: PeerMessageSound) {
        self.value = value
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
                
        switch try container.decode(Int32.self, forKey: "s1.v") {
            case PeerMessageSoundValue.none.rawValue:
                self.value = .none
            case PeerMessageSoundValue.bundledModern.rawValue:
                self.value = .bundledModern(id: try container.decode(Int32.self, forKey: "s1.i"))
            case PeerMessageSoundValue.bundledClassic.rawValue:
                self.value = .bundledClassic(id: try container.decode(Int32.self, forKey: "s1.i"))
            case PeerMessageSoundValue.default.rawValue:
                self.value = .default
        case PeerMessageSoundValue.cloud.rawValue:
            self.value = .cloud(fileId: try container.decode(Int64.self, forKey: "s1.i"))
            default:
                self.value = .bundledModern(id: 0)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        switch self.value {
            case .none:
                try container.encode(PeerMessageSoundValue.none.rawValue, forKey: "s1.v")
            case let .bundledModern(id):
                try container.encode(PeerMessageSoundValue.bundledModern.rawValue, forKey: "s1.v")
                try container.encode(id, forKey: "s1.i")
            case let .bundledClassic(id):
                try container.encode(PeerMessageSoundValue.bundledClassic.rawValue, forKey: "s1.v")
                try container.encode(id, forKey: "s1.i")
            case .default:
                try container.encode(PeerMessageSoundValue.default.rawValue, forKey: "s1.v")
        case .cloud(fileId: let fileId):
            try container.encode(PeerMessageSoundValue.cloud.rawValue, forKey: "s1.v")
            try container.encode(fileId, forKey: "s1.i")
        }
    }
}



public struct InAppNotificationSettings: Codable, SettingsRecord, Equatable {
    
    public var enabled: Bool
    public var playSounds: Bool
    public var tone: PeerMessageSound
    public var displayPreviews: Bool
    public var muteUntil: Int32
    public var totalUnreadCountDisplayStyle: TotalUnreadCountDisplayStyle
    public var totalUnreadCountDisplayCategory: TotalUnreadCountDisplayCategory
    public var totalUnreadCountIncludeTags: PeerSummaryCounterTags
    public var notifyAllAccounts: Bool
    public var showNotificationsOutOfFocus: Bool
    public var badgeEnabled: Bool
    public var requestUserAttention: Bool
    
    public var deprecatedNotice: Int32?
    
    public static var defaultSettings: InAppNotificationSettings {
        return InAppNotificationSettings(enabled: true, playSounds: true, tone: .default, displayPreviews: true, muteUntil: 0, totalUnreadCountDisplayStyle: .filtered, totalUnreadCountDisplayCategory: .chats, totalUnreadCountIncludeTags: .all, notifyAllAccounts: true, showNotificationsOutOfFocus: true, badgeEnabled: true, requestUserAttention: false, deprecatedNotice: nil)
    }
}

extension InAppNotificationSettings {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        
        self.enabled = try container.decode(Int32.self, forKey: "e") != 0
        self.playSounds = try container.decode(Int32.self, forKey: "s") != 0
        self.tone = try container.decodeIfPresent(PeerMessageSoundNativeCodable.self, forKey: "tone")?.value ?? .default
        self.displayPreviews = try container.decode(Int32.self, forKey: "p") != 0
        self.muteUntil = try container.decode(Int32.self, forKey: "m2")
        self.notifyAllAccounts = try container.decode(Bool.self, forKey: "naa")
        self.totalUnreadCountDisplayStyle = TotalUnreadCountDisplayStyle(rawValue: try container.decode(Int32.self, forKey: "tds")) ?? .filtered
        self.totalUnreadCountDisplayCategory = TotalUnreadCountDisplayCategory(rawValue: try container.decode(Int32.self, forKey: "totalUnreadCountDisplayCategory")) ?? .chats

        if let value = try container.decodeIfPresent(Int32.self, forKey: "totalUnreadCountIncludeTags_2") {
            self.totalUnreadCountIncludeTags = PeerSummaryCounterTags(rawValue: value)
        } else {
            self.totalUnreadCountIncludeTags = .all
        }
        self.showNotificationsOutOfFocus = try container.decode(Int32.self, forKey: "snoof") != 0
        self.badgeEnabled = try container.decode(Bool.self, forKey: "badge")
        self.requestUserAttention = try container.decode(Bool.self, forKey: "requestUserAttention")
        self.deprecatedNotice = try container.decodeIfPresent(Int32.self, forKey: "deprecatedNotice1")
        
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(Int32(self.enabled ? 1 : 0), forKey: "e")
        try container.encode(Int32(self.playSounds ? 1 : 0), forKey: "s")
        try container.encode(PeerMessageSoundNativeCodable(self.tone), forKey: "tone")
        try container.encode(Int32(self.displayPreviews ? 1 : 0), forKey: "p")
        try container.encode(self.muteUntil, forKey: "m2")
        try container.encode(self.notifyAllAccounts, forKey: "naa")
        try container.encode(self.totalUnreadCountDisplayStyle.rawValue, forKey: "tds")
        try container.encode(self.totalUnreadCountDisplayCategory.rawValue, forKey: "totalUnreadCountDisplayCategory")
        try container.encode(self.totalUnreadCountIncludeTags.rawValue, forKey: "totalUnreadCountIncludeTags_2")
        try container.encode(Int32(self.showNotificationsOutOfFocus ? 1 : 0), forKey: "snoof")
        try container.encode(self.badgeEnabled, forKey: "badge")
        try container.encode(self.requestUserAttention, forKey: "requestUserAttention")
        try container.encodeIfPresent(self.deprecatedNotice, forKey: "deprecatedNotice1")
    }
}

public func updateInAppNotificationSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (InAppNotificationSettings) -> InAppNotificationSettings) -> Signal<Void, NoError> {
    return accountManager.updateSetting(ApplicationSharedPreferencesKeys.inAppNotificationSettings, default: .defaultSettings, f)
}

public func appNotificationSettings(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<InAppNotificationSettings, NoError> {
    return accountManager.observeSetting(ApplicationSharedPreferencesKeys.inAppNotificationSettings, default: InAppNotificationSettings.defaultSettings)
}
public func globalNotificationSettings(postbox: Postbox) -> Signal<GlobalNotificationSettingsSet, NoError> {
    return postbox.preferencesView(keys: [PreferencesKeys.globalNotifications]) |> map { view in
        let viewSettings: GlobalNotificationSettingsSet
        if let settings = view.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self) {
            viewSettings = settings.effective
        } else {
            viewSettings = GlobalNotificationSettingsSet.defaultSettings
        }
        return viewSettings
    }
}
