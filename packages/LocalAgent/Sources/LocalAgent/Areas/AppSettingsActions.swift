import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public struct LocalAgentAppSetting {
    public let key: String
    public let group: String
    public let title: String
    public let options: (() -> [String])?
    public let read: (any AccountContextProtocol) -> Signal<Any, NoError>
    public let write: (any AccountContextProtocol, Any) -> Signal<Void, NoError>

    public init(key: String, group: String, title: String, options: (() -> [String])? = nil, read: @escaping (any AccountContextProtocol) -> Signal<Any, NoError>, write: @escaping (any AccountContextProtocol, Any) -> Signal<Void, NoError>) {
        self.key = key
        self.group = group
        self.title = title
        self.options = options
        self.read = read
        self.write = write
    }
}

public struct LocalAgentAppSettingValue {
    public let key: String
    public let group: String
    public let title: String
    public let value: Any
    public let options: [String]?

    public init(key: String, group: String, title: String, value: Any, options: [String]?) {
        self.key = key
        self.group = group
        self.title = title
        self.value = value
        self.options = options
    }

    var json: [String: Any] {
        var object: [String: Any] = ["key": key, "title": title, "value": value]
        if let options {
            object["options"] = options
        }
        return object
    }

    func validated(_ raw: Any) -> Result<Any, LocalAgentActionError> {
        if let options {
            let text = "\(raw)".trimmingCharacters(in: .whitespacesAndNewlines)
            guard let match = options.first(where: { $0.lowercased() == text.lowercased() }) else {
                return .failure(.invalid("\(key) is one of: " + options.joined(separator: ", ")))
            }
            return .success(match)
        }
        if let flag = raw as? Bool {
            return .success(flag)
        }
        switch "\(raw)".lowercased() {
        case "true", "on", "yes":
            return .success(true)
        case "false", "off", "no":
            return .success(false)
        default:
            return .failure(.invalid("\(key) is true or false"))
        }
    }
}

public protocol LocalAgentAppSettingsEnvironment: AnyObject {
    func appSettings() -> [LocalAgentAppSettingValue]?
    func setAppSettings(_ values: [String: Any]) -> String?
}

public extension LocalAgentAppSettingsEnvironment {
    func appSettings() -> [LocalAgentAppSettingValue]? {
        return nil
    }

    func setAppSettings(_ values: [String: Any]) -> String? {
        return "app settings are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performAppSettings(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "app_settings":
            let group = LocalAgentActionDispatcher.string(params["group"])?.lowercased()
            return confirmIfNeeded(rule, request(L10n.appSettingsActionsSeeSettings)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let settings = self.environment.appSettings() else {
                    return .failure(.failed(L10n.appSettingsActionsSettingsUnavailable))
                }
                let groups = Array(Set(settings.map(\.group))).sorted()
                let shown = settings.filter { group == nil || $0.group.lowercased() == group || $0.key.lowercased() == group || $0.key.lowercased().hasPrefix(group! + ".") }
                guard !shown.isEmpty else {
                    return .failure(.invalid("group is a key, a key prefix like power, or one of: " + groups.joined(separator: ", ")))
                }
                var grouped: [String: [[String: Any]]] = [:]
                for setting in shown {
                    grouped[setting.group, default: []].append(setting.json)
                }
                return .success(["settings": grouped, "note": "set_app_settings changes them by key."])
            }
        case "set_app_settings":
            var wanted: [String: Any] = params["settings"] as? [String: Any] ?? [:]
            if let key = LocalAgentActionDispatcher.string(params["key"]), let value = params["value"] {
                wanted[key] = value
            }
            guard !wanted.isEmpty, wanted.count <= 30 else {
                return .failure(.invalid("pass key and value, or settings: {key: value} (up to 30); app_settings lists the keys"))
            }
            guard let settings = environment.appSettings() else {
                return .failure(.failed(L10n.appSettingsActionsSettingsUnavailable))
            }
            var values: [String: Any] = [:]
            var changes: [String] = []
            for key in wanted.keys.sorted() {
                guard let setting = settings.first(where: { $0.key == key }) else {
                    return .failure(.invalid("no setting \(key); app_settings lists the keys"))
                }
                switch setting.validated(wanted[key]!) {
                case let .failure(error):
                    return .failure(error)
                case let .success(value):
                    if "\(value)" != "\(setting.value)" {
                        values[key] = value
                        let shown = (value as? Bool).map { $0 ? "on" : "off" } ?? "\(value)"
                        changes.append("\(setting.group) → \(setting.title): \(shown)")
                    }
                }
            }
            guard !values.isEmpty else {
                return .success(["changed": false, "note": "Everything already has these values."])
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.appSettingsActionsChangeSettings, text: L10n.appSettingsActionsSettingsChanges + changes.joined(separator: "\n"), actionTitle: L10n.appSettingsActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setAppSettings(values) {
                    return .failure(.failed(error))
                }
                let now = self.environment.appSettings() ?? []
                return .success(["changed": true, "settings": now.filter { values[$0.key] != nil }.map(\.json)])
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func appSettings() -> [LocalAgentAppSettingValue]? {
        guard let settings = LocalAgentHooks.shared?.appSettings, !settings.isEmpty else {
            return nil
        }
        let context = self.context
        return settings.compactMap { setting in
            guard let value = wait(setting.read(context) |> take(1), timeout: 10) else {
                return nil
            }
            return LocalAgentAppSettingValue(key: setting.key, group: setting.group, title: setting.title, value: value, options: setting.options.flatMap { onMain($0) })
        }
    }

    func setAppSettings(_ values: [String: Any]) -> String? {
        guard let settings = LocalAgentHooks.shared?.appSettings else {
            return L10n.appSettingsActionsSettingsNotAvailable
        }
        for (key, value) in values.sorted(by: { $0.key < $1.key }) {
            guard let setting = settings.first(where: { $0.key == key }) else {
                return L10n.appSettingsActionsSettingMissing(key)
            }
            guard wait(setting.write(context, value) |> then(.single(())) |> take(1), timeout: 10) != nil else {
                return L10n.appSettingsActionsSettingChangeFailed(setting.title)
            }
        }
        return nil
    }
}
