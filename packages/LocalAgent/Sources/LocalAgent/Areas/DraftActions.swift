import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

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
            self.confirmIfNeeded(rule, self.request(L10n.draftActionsReadDraft(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let draft = self.environment.readDraft(chat) else {
                    return .failure(.failed(L10n.draftActionsReadUnavailable(chat.title)))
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
                    result["note"] = L10n.draftActionsEditingNote(Int(id))
                } else {
                    result["note"] = L10n.draftActionsUnsentDraftNote
                }
                return .success(result)
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func readDraft(_ chat: LocalAgentChat) -> LocalAgentDraft? {
        guard let hook = LocalAgentHooks.shared?.readDraft, let peerId = peerId(chat) else {
            return nil
        }
        return wait(hook(context, peerId) |> take(1), timeout: 10) ?? nil
    }
}
