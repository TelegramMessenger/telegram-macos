import Foundation
import Localization
import SwiftSignalKit
import TelegramContext

public protocol LocalAgentAppearanceExtrasEnvironment: AnyObject {
    func setAppAccent(_ index: Int) -> String?
    func setNightSchedule(from: Int, to: Int) -> String?
}

public extension LocalAgentAppearanceExtrasEnvironment {
    func setAppAccent(_ index: Int) -> String? {
        return L.appearanceExtrasActions.accentUnavailable
    }

    func setNightSchedule(from: Int, to: Int) -> String? {
        return L.appearanceExtrasActions.nightScheduleUnavailable
    }
}

extension TelegramAgentEnvironment {
    func setAppAccent(_ index: Int) -> String? {
        guard let signal = AppActions.perform(.localAgentSetAppAccent, context, index) else {
            return L.appearanceExtrasActions.accentUnavailable
        }
        guard let applied = wait(signal |> take(1), timeout: 10) else {
            return L.appearanceExtrasActions.changeFailed
        }
        return applied ? nil : L.appearanceExtrasActions.accentMissing(index)
    }

    func setNightSchedule(from: Int, to: Int) -> String? {
        guard let signal = AppActions.perform(.localAgentSetNightSchedule, context, (Int32(from), Int32(to))) else {
            return L.appearanceExtrasActions.nightScheduleUnavailable
        }
        return wait(signal |> then(.single(())) |> take(1), timeout: 10) == nil ? L.appearanceExtrasActions.changeFailed : nil
    }
}
