import Cocoa
import Localization
import AppIntents
import LocalAgent

private func activeAgentContext() -> AccountContext? {
    return appDelegate?.currentContext
}

@available(macOS 13.0, *)
struct AgentIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String

    var localizedStringResource: LocalizedStringResource {
        return "\(message)"
    }
}

@available(macOS 13.0, *)
@MainActor
private func performAgentAction(_ action: String, params: [String: Any]) async throws -> Any {
    guard let context = activeAgentContext() else {
        throw AgentIntentError(message: strings().agentScriptingLogInToTelegramFirst)
    }
    return try await withCheckedThrowingContinuation { continuation in
        LocalAgentScripting.perform(context: context, action: action, params: params) { result in
            switch result {
            case let .success(value):
                continuation.resume(returning: value)
            case let .failure(error):
                continuation.resume(throwing: AgentIntentError(message: error.text))
            }
        }
    }
}

#if HARNESS
@available(macOS 13.0, *)
struct AskTelegramAgentIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask Telegram Agent" //TODOLANG
    static var description = IntentDescription("Ask the local agent that runs in an isolated VM on this Mac.") //TODOLANG

    @Parameter(title: "Question") //TODOLANG
    var question: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let question = self.question
        let reply: String = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.main.async {
                LocalAgentScripting.ask(question) { result in
                    switch result {
                    case let .success(reply):
                        continuation.resume(returning: reply)
                    case let .failure(error):
                        continuation.resume(throwing: AgentIntentError(message: error.text))
                    }
                }
            }
        }
        return .result(value: reply, dialog: "\(reply)")
    }
}
#endif

@available(macOS 13.0, *)
struct OpenTelegramChatIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Telegram Chat" //TODOLANG
    static var description = IntentDescription("Open a chat by @username or chat id.") //TODOLANG
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Chat") //TODOLANG
    var chat: String

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try await performAgentAction("open_chat", params: ["chat": chat])
        return .result()
    }
}

@available(macOS 13.0, *)
struct DraftTelegramMessageIntent: AppIntent {
    static var title: LocalizedStringResource = "Draft Telegram Message" //TODOLANG
    static var description = IntentDescription("Open a chat with a draft in its input field. Nothing is sent until you press Send.") //TODOLANG
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Chat") //TODOLANG
    var chat: String

    @Parameter(title: "Text") //TODOLANG
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try await performAgentAction("draft_message", params: ["chat": chat, "text": text])
        return .result()
    }
}

@available(macOS 13.0, *)
struct TelegramUnreadCountIntent: AppIntent {
    static var title: LocalizedStringResource = "Telegram Unread Count" //TODOLANG
    static var description = IntentDescription("The number of unread Telegram messages.") //TODOLANG

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let object = try await performAgentAction("unread_count", params: [:])
        let count = (object as? [String: Any])?["messages"] as? Int ?? 0
        return .result(value: count, dialog: IntentDialog(stringLiteral: Localization.strings().agentScriptingUnreadOther(count)))
    }
}

@available(macOS 13.0, *)
struct TelegramUnreadChatsIntent: AppIntent {
    static var title: LocalizedStringResource = "Telegram Unread Chats" //TODOLANG
    static var description = IntentDescription("Chats with unread messages and the latest message of each, as text.") //TODOLANG

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let object = try await performAgentAction("unread_chats", params: ["limit": 10])
        let text = LocalAgentScripting.unreadSummary(object)
        return .result(value: text, dialog: "\(text)")
    }
}

@available(macOS 13.0, *)
struct SendTelegramMessageIntent: AppIntent {
    static var title: LocalizedStringResource = "Send Telegram Message" //TODOLANG
    static var description = IntentDescription("Send a message to a chat by @username or chat id. Telegram asks you to confirm before it goes out.") //TODOLANG
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Chat") //TODOLANG
    var chat: String

    @Parameter(title: "Text") //TODOLANG
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try await performAgentAction("send_message", params: ["chat": chat, "text": text])
        return .result()
    }
}

@available(macOS 13.0, *)
struct TelegramAgentShortcuts: AppShortcutsProvider {
    #if HARNESS
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskTelegramAgentIntent(), phrases: ["Ask \(.applicationName) agent"])
        AppShortcut(intent: TelegramUnreadCountIntent(), phrases: ["How many unread messages in \(.applicationName)"])
    }
    #else
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TelegramUnreadCountIntent(), phrases: ["How many unread messages in \(.applicationName)"])
    }
    #endif
}
