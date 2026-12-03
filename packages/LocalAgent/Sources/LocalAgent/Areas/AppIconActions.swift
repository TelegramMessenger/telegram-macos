import Foundation
import Localization
import SwiftSignalKit
import TelegramContext

public struct LocalAgentAppIcon: Equatable {
    public let file: String
    public let premium: Bool
    public let selected: Bool

    public init(file: String, premium: Bool, selected: Bool) {
        self.file = file
        self.premium = premium
        self.selected = selected
    }

    var name: String {
        return file.hasSuffix(".icns") ? String(file.dropLast(5)) : file
    }

    var json: [String: Any] {
        return ["name": name, "premium": premium, "selected": selected]
    }
}

public protocol LocalAgentAppIconEnvironment: AnyObject {
    func appIcons() -> (icons: [LocalAgentAppIcon], premium: Bool)?
    func setAppIcon(_ file: String) -> Bool
}

public extension LocalAgentAppIconEnvironment {
    func appIcons() -> (icons: [LocalAgentAppIcon], premium: Bool)? {
        return nil
    }

    func setAppIcon(_ file: String) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performAppIcon(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "app_icon" else {
            return nil
        }
        guard let loaded = environment.appIcons() else {
            return .failure(.failed(L.appIconActions.iconsLoadFailed))
        }
        guard let wanted = LocalAgentActionDispatcher.string(params["icon"])?.trimmingCharacters(in: .whitespaces), !wanted.isEmpty else {
            return .success(["icons": loaded.icons.map(\.json), "note": L.appIconActions.changeIconNote])
        }
        guard let icon = loaded.icons.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame || $0.file.caseInsensitiveCompare(wanted) == .orderedSame }) else {
            return .failure(.invalid("no icon \(wanted); app_icon without icon lists them"))
        }
        if icon.premium && !loaded.premium {
            return .failure(.failed(L.appIconActions.premiumRequired(icon.name)))
        }
        if icon.selected {
            return .success(["icon": icon.name, "changed": false])
        }
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L.appIcon.actionsChangeIcon, text: L.appIcon.actionsIconConfirmation(icon.name), actionTitle: L.appIcon.actionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
            guard self.environment.setAppIcon(icon.file) else {
                return .failure(.failed(L.appIconActions.changeFailed))
            }
            return .success(["icon": icon.name, "changed": true])
        }
    }
}

extension TelegramAgentEnvironment {
    func appIcons() -> (icons: [LocalAgentAppIcon], premium: Bool)? {
        guard let signal = AppActions.perform(.localAgentAppIconsRead, context) else {
            return nil
        }
        return wait(signal |> take(1), timeout: 10)
    }

    func setAppIcon(_ file: String) -> Bool {
        guard let signal = AppActions.perform(.localAgentAppIconsWrite, context, file) else {
            return false
        }
        return wait(signal |> then(.single(())) |> take(1), timeout: 10) != nil
    }
}
