import Foundation

extension AppHooks {
    public static let chatAgentTitle = "Mentions and replies to you"
    public static let chatAgentInstructions = "You are in this Telegram chat for the user. When someone here mentions the user or replies to them, tell the user in one short line only if it needs them; otherwise answer NOTHING."

    public func chatAgentHooks(_ agent: Int, in chat: String, account: String? = nil) -> [AppHook] {
        return all.filter { $0.agent == agent && $0.chats?.contains(chat) == true && TaskToolHandler.sameAccount($0.reportTo, account) }
    }

    public func isInChat(_ agent: Int, chat: String) -> Bool {
        return chatAgentHooks(agent, in: chat).contains { !$0.paused }
    }

    public func addToChat(agent: Int, chat rawChat: String, reportTo: String?) -> Result<(hook: AppHook, added: Bool), HarnessFailure> {
        let chat = rawChat.trimmingCharacters(in: .whitespaces)
        guard Int64(chat) != nil else {
            return .failure(HarnessFailure("\(rawChat) is not a chat id; use the numeric id from the chat's context line, list_chats or chat_info"))
        }
        let active = chatAgentHooks(agent, in: chat).filter { !$0.paused }
        let tie = active.first { $0.event == .mentionReceived && $0.title == AppHooks.chatAgentTitle }
        guard let current = tie ?? active.first else {
            return join(agent: agent, chat: chat, reportTo: reportTo)
        }
        guard let tie, let reportTo, let elsewhere = tie.reportTo, elsewhere != reportTo, TaskToolHandler.sameAccount(elsewhere, reportTo) else {
            return .success((current, false))
        }
        let joined = join(agent: agent, chat: chat, reportTo: reportTo)
        guard case .success = joined else {
            return joined
        }
        let rest = (tie.chats ?? []).filter { $0 != chat }
        if rest.isEmpty {
            _ = remove(id: tie.id)
        } else {
            _ = update(id: tie.id, chats: .some(rest))
        }
        return joined
    }

    private func join(agent: Int, chat: String, reportTo: String?) -> Result<(hook: AppHook, added: Bool), HarnessFailure> {
        if let shared = all.first(where: { $0.agent == agent && $0.event == .mentionReceived && !$0.paused && $0.chats != nil && $0.title == AppHooks.chatAgentTitle && $0.reportTo == reportTo && $0.chats?.contains(chat) != true }) {
            return update(id: shared.id, chats: .some((shared.chats ?? []) + [chat])).map { ($0, true) }
        }
        return create(event: AppHook.Event.mentionReceived.rawValue, instructions: AppHooks.chatAgentInstructions, title: AppHooks.chatAgentTitle, agent: agent, chats: [chat], reportTo: reportTo).map { ($0, true) }
    }

    public func removeFromChat(agent: Int, chat rawChat: String, account: String? = nil) -> Int {
        let chat = rawChat.trimmingCharacters(in: .whitespaces)
        var changed = 0
        for hook in chatAgentHooks(agent, in: chat, account: account) {
            let rest = (hook.chats ?? []).filter { $0 != chat }
            if rest.isEmpty {
                if remove(id: hook.id) {
                    changed += 1
                }
            } else if case .success = update(id: hook.id, chats: .some(rest)) {
                changed += 1
            }
        }
        return changed
    }
}
