import Foundation
import Localization

public struct AIAssistantProtectedChat: Equatable {
    public let title: String

    public init(title: String) {
        self.title = title
    }

    public var notice: String {
        return LocalAgentActionError.neverAvailable(title).text
    }

    public var placeholder: String {
        return strings().aiAssistantProtectedChatPlaceholder
    }

    public var agentScope: String {
        return "\n\n[This conversation was opened from the Telegram chat \"\(title)\". It is a secret chat or Telegram's service notifications, which are never available to you: don't read, search or act on it with the telegram tools. Answer what doesn't need its messages; if the request needs them, say in one short line that this chat is protected and you can't read it.]"
    }

    public func blocks(_ shortcut: AIShortcut, focused: Bool) -> Bool {
        return !focused && AIShortcutScript.needsChat(shortcut.script)
    }

    public func needsNotice(shown: [String]) -> Bool {
        return !shown.contains(notice)
    }

    public static func chipsHaveChat(_ hasChat: Bool, protected: AIAssistantProtectedChat?) -> Bool {
        return hasChat && protected == nil
    }
}
