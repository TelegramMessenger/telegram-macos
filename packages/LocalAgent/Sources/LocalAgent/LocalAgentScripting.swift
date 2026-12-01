import Foundation
import Localization
import TelegramContext

public enum LocalAgentScripting {
    public static let chat: Int64 = 1
    public static let permissions = LocalAgentPermissions(fullAccess: false, actions: [
        "list_chats": .allow,
        "search_chats": .allow,
        "unread_count": .allow,
        "open_chat": .allow,
        "draft_message": .allow,
        "unread_chats": .allow,
        "send_message": .confirm
    ])

    public static func unreadSummary(_ object: Any) -> String {
        let chats = ((object as? [String: Any])?["chats"] as? [[String: Any]]) ?? []
        guard !chats.isEmpty else {
            return strings().localAgentScriptingNoUnreadChats
        }
        return chats.map { chat -> String in
            let title = chat["title"] as? String ?? strings().localAgentScriptingChat
            let unread = (chat["unread"] as? NSNumber)?.intValue ?? 0
            let last = ((chat["messages"] as? [[String: Any]])?.last?["text"] as? String)?.replacingOccurrences(of: "\n", with: " ") ?? ""
            let preview = last.count > 120 ? String(last.prefix(119)) + "…" : last
            return preview.isEmpty ? "\(title) (\(unread))" : "\(title) (\(unread)): \(preview)"
        }.joined(separator: "\n")
    }

    private static let queue = DispatchQueue(label: "LocalAgentScripting", qos: .default, attributes: .concurrent)

    public static func ask(_ text: String, client: LocalAgentClient = LocalAgentClient(), completion: @escaping (Result<String, LocalAgentError>) -> Void) {
        let access = LocalAgentOperationAccess(gates: [.shared])
        queue.async {
            let result: Result<String, LocalAgentError> = access.isValid ? access.perform { client.isAvailable ? client.send(chat: chat, text: text) : .failure(.unavailable) } : .failure(.agent(LocalAgentActionError.passcodeLocked.text))
            DispatchQueue.main.async {
                completion(access.isValid ? result : .failure(.agent(LocalAgentActionError.passcodeLocked.text)))
            }
        }
    }

    public static func perform(context: any AccountContextProtocol, action: String, params: [String: Any], completion: @escaping (Result<Any, LocalAgentActionError>) -> Void) {
        perform(environment: TelegramAgentEnvironment(context: context), action: action, params: params, completion: completion)
    }

    public static func perform(environment: LocalAgentEnvironment, action: String, params: [String: Any], completion: @escaping (Result<Any, LocalAgentActionError>) -> Void) {
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { permissions }).authorizedDispatcher()
        queue.async {
            let result = dispatcher.perform(action: action, params: params)
            DispatchQueue.main.async {
                completion(dispatcher.authorizedResult(result))
            }
        }
    }
}
