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
            return .failure(.failed(L.defaultAutoDeleteActions.loadFailed))
        }
        guard params["seconds"] != nil else {
            return .success(["seconds": current, "note": L.defaultAutoDeleteActions.newChatsNote])
        }
        guard let seconds = LocalAgentActionDispatcher.optionalInt(params["seconds"]), (0 ... 31_536_000).contains(seconds) else {
            return .failure(.invalid("seconds is 0 (off) to 31536000 (a year), e.g. 86400 for a day"))
        }
        guard seconds != current else {
            return .success(["seconds": seconds, "changed": false])
        }
        let what = seconds == 0 ? L.defaultAutoDelete.actionsDisableTimer : L.defaultAutoDelete.actionsEnableTimer(LocalAgentActionDispatcher.duration(seconds))
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L.defaultAutoDelete.actionsChangeAutoDelete, text: L.defaultAutoDelete.actionsChangeConfirmation(what), actionTitle: L.defaultAutoDelete.actionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
            guard self.environment.setDefaultAutoDelete(seconds) else {
                return .failure(.failed(L.defaultAutoDeleteActions.changeFailed))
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
