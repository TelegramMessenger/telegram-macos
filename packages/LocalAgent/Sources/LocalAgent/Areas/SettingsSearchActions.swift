import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public struct LocalAgentSettingItem: Equatable {
    public let id: Int64
    public let title: String
    public let path: [String]

    public init(id: Int64, title: String, path: [String]) {
        self.id = id
        self.title = title
        self.path = path
    }
}

public protocol LocalAgentSettingsSearchEnvironment: AnyObject {
    func searchSettings(_ query: String) -> [LocalAgentSettingItem]?
    func openSetting(_ id: Int64) -> Bool
}

public extension LocalAgentSettingsSearchEnvironment {
    func searchSettings(_ query: String) -> [LocalAgentSettingItem]? {
        return nil
    }

    func openSetting(_ id: Int64) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performSettingsSearch(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "search_settings":
            guard let query = LocalAgentActionDispatcher.string(params["query"])?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
                return .failure(.invalid("query is required, e.g. \"notifications sound\""))
            }
            return confirmIfNeeded(rule, request(L.settingsSearchActions.searchSettings)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let items = self.environment.searchSettings(query) else {
                    return .failure(.failed(L.settingsSearchActions.searchUnavailable))
                }
                return .success(["settings": items.map { ["id": String($0.id), "title": $0.title, "path": $0.path.joined(separator: " › ")] }])
            }
        case "open_setting":
            guard let raw = LocalAgentActionDispatcher.string(params["id"]) ?? (params["id"] as? NSNumber)?.stringValue, let id = Int64(raw) else {
                return .failure(.invalid("id is required: a setting id from search_settings"))
            }
            return confirmIfNeeded(rule, request(L.settingsSearchActions.openSettings)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard self.environment.openSetting(id) else {
                    return .failure(.failed(L.settingsSearchActions.settingNotFound(raw)))
                }
                return .success(["opened": true])
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func searchSettings(_ query: String) -> [LocalAgentSettingItem]? {
        guard let signal = AppActions.perform(.localAgentSearchSettings, context, query) else {
            return nil
        }
        return wait(signal, timeout: 10)
    }

    func openSetting(_ id: Int64) -> Bool {
        guard let signal = AppActions.perform(.localAgentOpenSetting, context, id) else {
            return false
        }
        return wait(signal, timeout: 10) ?? false
    }
}
