import Foundation

struct GroupCallEngineSelection: Equatable {
    static let customEngineAppConfigurationKey = "ios_calls_group_custom_impl"

    var usesReferenceEngine: Bool

    static func resolve(appConfigCustomEngine: Bool, isStream: Bool) -> GroupCallEngineSelection {
        if isStream {
            return GroupCallEngineSelection(usesReferenceEngine: false)
        }
        return GroupCallEngineSelection(usesReferenceEngine: !appConfigCustomEngine)
    }

    static func appConfigSwitchIsOn(_ value: Any?) -> Bool {
        if let value = value as? Double {
            return value != 0.0
        }
        if let value = value as? Bool {
            return value
        }
        return false
    }

    var shareUsesReferenceEngine: Bool {
        return self.usesReferenceEngine
    }

    func buildsReferenceEngine(bridgeSupportsReferenceEngine: Bool) -> Bool {
        return self.usesReferenceEngine && bridgeSupportsReferenceEngine
    }
}
