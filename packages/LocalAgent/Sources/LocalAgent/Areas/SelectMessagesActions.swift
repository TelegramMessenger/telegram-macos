import Localization
import Foundation
import Postbox
import TelegramCore
import TelegramContext

public protocol LocalAgentSelectMessagesEnvironment: AnyObject {
    func selectMessages(_ chat: LocalAgentChat, ids: [Int32]) -> Bool
}

public extension LocalAgentSelectMessagesEnvironment {
    func selectMessages(_ chat: LocalAgentChat, ids: [Int32]) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performSelectMessages(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "select_messages" else {
            return nil
        }
        let ids = ((params["message_ids"] as? [Any]) ?? []).compactMap { LocalAgentActionDispatcher.optionalInt($0) }.filter { $0 > 0 && $0 <= Int(Int32.max) }
        guard !ids.isEmpty, ids.count <= 100 else {
            return .failure(.invalid("message_ids lists 1 to 100 message ids from read_messages"))
        }
        return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
            return self.confirmIfNeeded(rule, self.request(L.selectMessagesActions.selectMessages(ids.count, chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard self.environment.selectMessages(chat, ids: ids.map(Int32.init)) else {
                    return .failure(.failed(L.selectMessagesActions.chatUnavailable))
                }
                return .success(["chat": chat.json, "selected": ids, "note": L.selectMessagesActions.selectionNote])
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func selectMessages(_ chat: LocalAgentChat, ids: [Int32]) -> Bool {
        guard AppActions.isRegistered(.localAgentSelectMessages), let peerId = peerId(chat) else {
            return false
        }
        let context = self.context
        let messageIds = ids.map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) }
        self.onMainAsync {
            AppActions.perform(.localAgentSelectMessages, context, (peerId, messageIds))
        }
        return true
    }
}
