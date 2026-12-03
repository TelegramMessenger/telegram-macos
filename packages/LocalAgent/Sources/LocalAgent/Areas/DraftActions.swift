import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public struct LocalAgentDraft: Equatable {
    public var text: String
    public var isOpen: Bool
    public var editingMessageId: Int32?
    public var replyToMessageId: Int32?

    public init(text: String, isOpen: Bool, editingMessageId: Int32? = nil, replyToMessageId: Int32? = nil) {
        self.text = text
        self.isOpen = isOpen
        self.editingMessageId = editingMessageId
        self.replyToMessageId = replyToMessageId
    }
}

public protocol LocalAgentDraftEnvironment: AnyObject {
    func readDraft(_ chat: LocalAgentChat) -> LocalAgentDraft?
}

public extension LocalAgentDraftEnvironment {
    func readDraft(_ chat: LocalAgentChat) -> LocalAgentDraft? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func performDrafts(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "read_draft" else {
            return nil
        }
        return chat(params, permissions: permissions).flatMap { chat in
            self.confirmIfNeeded(rule, self.request(L.draft.actionsReadDraft(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let draft = self.environment.readDraft(chat) else {
                    return .failure(.failed(L.draftActions.readUnavailable(chat.title)))
                }
                var result: [String: Any] = ["chat": chat.json, "open": draft.isOpen]
                let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    result["has_draft"] = false
                } else {
                    result["has_draft"] = true
                    result["text"] = draft.text
                }
                if let id = draft.replyToMessageId {
                    result["reply_to"] = Int(id)
                }
                if let id = draft.editingMessageId {
                    result["editing_message_id"] = Int(id)
                    result["note"] = L.draftActions.editingNote(Int(id))
                } else {
                    result["note"] = L.draftActions.unsentDraftNote
                }
                return .success(result)
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func readDraft(_ chat: LocalAgentChat) -> LocalAgentDraft? {
        guard let peerId = peerId(chat), let signal = AppActions.perform(.localAgentReadDraft, context, peerId) else {
            return nil
        }
        return wait(signal |> take(1), timeout: 10) ?? nil
    }
}
