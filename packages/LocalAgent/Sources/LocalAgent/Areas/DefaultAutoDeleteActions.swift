import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentDefaultAutoDeleteEnvironment: AnyObject {
    func defaultAutoDelete() -> Int?
    func setDefaultAutoDelete(_ seconds: Int) -> Bool
}

public extension LocalAgentDefaultAutoDeleteEnvironment {
    func defaultAutoDelete() -> Int? {
        return nil
    }

    func setDefaultAutoDelete(_ seconds: Int) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performDefaultAutoDelete(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "default_auto_delete" else {
            return nil
        }
        guard let current = environment.defaultAutoDelete() else {
            return .failure(.failed(L10n.defaultAutoDeleteActionsLoadFailed))
        }
        guard params["seconds"] != nil else {
            return .success(["seconds": current, "note": L10n.defaultAutoDeleteActionsNewChatsNote])
        }
        guard let seconds = LocalAgentActionDispatcher.optionalInt(params["seconds"]), (0 ... 31_536_000).contains(seconds) else {
            return .failure(.invalid("seconds is 0 (off) to 31536000 (a year), e.g. 86400 for a day"))
        }
        guard seconds != current else {
            return .success(["seconds": seconds, "changed": false])
        }
        let what = seconds == 0 ? L10n.defaultAutoDeleteActionsDisableTimer : L10n.defaultAutoDeleteActionsEnableTimer(LocalAgentActionDispatcher.duration(seconds))
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.defaultAutoDeleteActionsChangeAutoDelete, text: L10n.defaultAutoDeleteActionsChangeConfirmation(what), actionTitle: L10n.defaultAutoDeleteActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
            guard self.environment.setDefaultAutoDelete(seconds) else {
                return .failure(.failed(L10n.defaultAutoDeleteActionsChangeFailed))
            }
            return .success(["seconds": seconds, "changed": true])
        }
    }
}

extension TelegramAgentEnvironment {
    func defaultAutoDelete() -> Int? {
        return wait(context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.GlobalAutoremoveTimeout()), timeout: 10).map { Int($0 ?? 0) }
    }

    func setDefaultAutoDelete(_ seconds: Int) -> Bool {
        return wait(context.engine.privacy.updateGlobalMessageRemovalTimeout(timeout: seconds == 0 ? nil : Int32(seconds)) |> then(.single(())) |> take(1), timeout: 15) != nil
    }
}
