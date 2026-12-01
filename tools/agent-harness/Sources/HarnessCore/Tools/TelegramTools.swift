import Foundation

extension ToolCatalog {
    public static var telegram: ToolService {
        return ToolService(id: "telegram", instructions: "Tools that act on the user's Telegram for macOS app through a permission policy the user controls.", unavailable: "Telegram actions are not available in this mode", parallelTools: telegramParallelReads, tools: TelegramCatalog.mcpTools + [attachmentTool])
    }

    public static let telegramParallelReads = ["read_messages", "get_messages", "message_context", "search_messages", "list_chats", "search_chats", "unread_count", "unread_chats", "chat_info", "chat_members", "read_comments", "list_folders", "list_topics", "list_contacts"]

    public static let attachmentTool = tool("open_attachment", "Save a file the user attached in the assistant chat into ~/uploads in this VM and return its path. Attachments are listed in the user's message with their ids.",
                                            ["id": ["type": "string", "description": "The attachment id from the user's message, e.g. up_1a2b3c."]], required: ["id"])

    public static var mac: ToolService {
        return ToolService(id: "mac", instructions: "Approved scripts that act on the user's Mac through Dictator. The user controls which ones run and confirms the rest.", unavailable: "Mac scripts are not available in this mode", tools: MacScripts.tools)
    }
}

final class TelegramToolHandler: ToolHandler {
    private let broker: ActionBroker

    init(broker: ActionBroker) {
        self.broker = broker
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        switch broker.call(action: tool, paramsJSON: body.isEmpty ? Data("{}".utf8) : body, fromAgent: true) {
        case let .success(data):
            return .ok((try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) ?? NSNull())
        case let .failure(message):
            return .fail(message)
        }
    }
}

final class MacScriptToolHandler: ToolHandler {
    private let scripts: MacScriptBroker

    init(scripts: MacScriptBroker) {
        self.scripts = scripts
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        switch scripts.call(name: tool, paramsJSON: body) {
        case let .success(data):
            return .ok((try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) ?? NSNull())
        case let .failure(message):
            return .fail(message)
        }
    }
}
