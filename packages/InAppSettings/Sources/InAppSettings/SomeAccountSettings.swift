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
}

public func updateSomeSettingsInteractively(engine: TelegramEngine, _ f: @escaping (SomeAccountSettings) -> SomeAccountSettings) -> Signal<Void, NoError> {
    return engine.updateSetting(ApplicationSpecificPreferencesKeys.someSettings, default: .defaultSettings, f)
}
