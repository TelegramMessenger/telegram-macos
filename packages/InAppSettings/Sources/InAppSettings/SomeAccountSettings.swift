import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore


public struct SomeAccountSettings: Codable, Equatable {
    public var lastChatReindexTime: Int32?
    public var appVersion: String?
    public var focusIntentStatusFallback: Int64?
    public var focusIntentStatusActive: Int64?
    public var focusIntentStatusEnabled: Bool
    public static var defaultSettings: SomeAccountSettings {
        return SomeAccountSettings(lastChatReindexTime: nil, appVersion: nil, focusIntentStatusFallback: nil, focusIntentStatusActive: nil, focusIntentStatusEnabled: false)
    }
    
    public init(lastChatReindexTime: Int32?, appVersion: String?, focusIntentStatusFallback: Int64?, focusIntentStatusActive: Int64?, focusIntentStatusEnabled: Bool) {
        self.lastChatReindexTime = lastChatReindexTime
        self.appVersion = appVersion
        self.focusIntentStatusFallback = focusIntentStatusFallback
        self.focusIntentStatusActive = focusIntentStatusActive
        self.focusIntentStatusEnabled = focusIntentStatusEnabled
    }

}

public func updateSomeSettingsInteractively(postbox: Postbox, _ f: @escaping (SomeAccountSettings) -> SomeAccountSettings) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.someSettings, { entry in
            let settings = entry?.get(SomeAccountSettings.self) ?? SomeAccountSettings.defaultSettings
            return PreferencesEntry(f(settings))
            
        })
    }
}
