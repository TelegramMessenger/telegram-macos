import Foundation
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

    public static func contents(context: any AccountContextProtocol, window: AssistantWindow, key: String, title: String, place: String, attachment: AIAssistantAttachment, newChat: @escaping () -> Void, greeting: String? = nil) -> AIAssistantChatContents {
        let chats = AIAssistantChats.shared(context: context)
        chats.settleLaunchChat()
        let storeKey = conversationStoreKey(key, account: context.account.id.int64)
        let stored = UserDefaults.standard.object(forKey: storeKey) as? Int
        let id = stored.map(Int32.init).flatMap { chats.store.conversation($0)?.id } ?? chats.freshChat(project: nil)
        UserDefaults.standard.set(Int(id), forKey: storeKey)
        let contents = chats.contents(id)
        contents.place = place
        if chats.store.conversation(id)?.title == AIAssistantConversations.defaultTitle {
            chats.rename(id, title: title)
        }
        contents.floatingWindow = window
        contents.attachment = attachment
        if let greeting { contents.greetIfEmpty(greeting) }
        contents.embeddedNewChat = {
            let fresh = chats.freshChat(project: nil)
            UserDefaults.standard.set(Int(fresh), forKey: storeKey)
            newChat()
        }
        return contents
    }
}
