import Foundation; import PlatformServices
import InputDataUI
import LoomSignalBridge
import TelegramContext
import TelegramCore
import LocalAgent

public typealias AssistantWindow = HandlerWindow & DesktopWindow

public enum AIAssistantEmbeddedChat {
    static func conversationStoreKey(_ key: String, account: Int64) -> String {
        "ai_floating_conversation_\(account)_" + key
    }

    static func conversation(key: String, title: String, chats: AIAssistantChats, place: AssistantPlace?) -> Int32 {
        let storeKey = conversationStoreKey(key, account: chats.context.account.id.int64)
        let stored = (UserDefaults.settings.object(forKey: storeKey) as? Int).flatMap(Int32.init(exactly:)).flatMap { chats.store.conversation($0)?.id }
        guard let id = stored ?? chats.freshChat(project: nil, in: place, shared: false) else { return AIAssistantConversation.mainId }
        UserDefaults.settings.set(Int(id), forKey: storeKey)
        if chats.store.conversation(id)?.title == AIAssistantConversations.defaultTitle { chats.rename(id, title: title) }
        return id
    }

    @discardableResult
    static func forget(_ id: Int32, account: Int64) -> Bool {
        let prefix = conversationStoreKey("", account: account)
        let keys = UserDefaults.settings.dictionaryRepresentation().filter { $0.key.hasPrefix(prefix) && $0.value as? Int == Int(id) }.map(\.key)
        keys.forEach(UserDefaults.settings.removeObject)
        return !keys.isEmpty
    }

    public static func contents(context: any AccountContextProtocol, window: AssistantWindow, key: String, title: String, place: String, attachment: AIAssistantAttachment, newChat: @escaping () -> Void, greeting: String? = nil) -> AIAssistantChatContents {
        let chats = AIAssistantChats.shared(context: context)
        chats.leaveEditor(in: window)
        chats.settleLaunchChat()
        let id = conversation(key: key, title: title, chats: chats, place: nil)
        let contents = chats.contents(id)
        contents.place = place
        (contents.floatingWindow, contents.editorWindow) = (window, window)
        contents.attachment = attachment
        if let greeting { contents.greetIfEmpty(greeting) }
        contents.embeddedNewChat = {
            let fresh = chats.freshChat(project: nil, in: .editor(id), shared: false)
            if let fresh { UserDefaults.settings.set(Int(fresh), forKey: conversationStoreKey(key, account: context.account.id.int64)) } else { chats.storeFull() }
            newChat()
        }
        return contents
    }
}
