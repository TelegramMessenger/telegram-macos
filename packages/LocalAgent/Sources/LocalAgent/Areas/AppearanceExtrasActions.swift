import Foundation
import Localization
import SwiftSignalKit

public protocol LocalAgentAppearanceExtrasEnvironment: AnyObject {
    func setAppAccent(_ index: Int) -> String?
    func setNightSchedule(from: Int, to: Int) -> String?
}

public extension LocalAgentAppearanceExtrasEnvironment {
    func setAppAccent(_ index: Int) -> String? {
        return L10n.appearanceExtrasActionsAccentUnavailable
    }

    func setNightSchedule(from: Int, to: Int) -> String? {
        return L10n.appearanceExtrasActionsNightScheduleUnavailable
    }
}

extension TelegramAgentEnvironment {
    func setAppAccent(_ index: Int) -> String? {
        guard let hook = LocalAgentHooks.shared?.setAppAccent else {
            return L10n.appearanceExtrasActionsAccentUnavailable
        }
        guard let applied = wait(hook(context, index) |> take(1), timeout: 10) else {
            return L10n.appearanceExtrasActionsChangeFailed
        }
        return applied ? nil : L10n.appearanceExtrasActionsAccentMissing(index)
    }

    func setNightSchedule(from: Int, to: Int) -> String? {
        guard let hook = LocalAgentHooks.shared?.setNightSchedule else {
            return L10n.appearanceExtrasActionsNightScheduleUnavailable
        }
        return wait(hook(context, Int32(from), Int32(to)) |> then(.single(())) |> take(1), timeout: 10) == nil ? L10n.appearanceExtrasActionsChangeFailed : nil
    }
}
