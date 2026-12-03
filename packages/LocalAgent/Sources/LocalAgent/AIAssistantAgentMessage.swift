import Foundation

public struct AIAssistantAgentMessage: Equatable {
    public let text: String
    public let chat: String?
    public let agent: Int
    public let agentName: String?
    public let sender: AIAssistantRecord.Sender?

    public init(text: String, chat: String?, agent: Int, agentName: String? = nil, sender: AIAssistantRecord.Sender? = nil) {
        self.text = text
        self.chat = chat
        self.agent = agent
        self.agentName = agentName
        self.sender = sender
    }

    public init?(_ params: [String: Any]) {
        guard let agent = AIAssistantRecord.Sender.agentId(params["agent"]) else {
            return nil
        }
        let from = params["from"].flatMap { $0 is NSNull ? nil : $0 }
        let sender = AIAssistantRecord.Sender(from)
        guard from == nil || sender != nil else {
            return nil
        }
        let text = (params["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return nil
        }
        let name = (params["agent_name"] as? String)?.split(whereSeparator: { $0.isNewline || $0 == "\t" }).joined(separator: " ").trimmingCharacters(in: .whitespaces) ?? ""
        self.text = text
        self.chat = params["chat"] as? String
        self.agent = agent
        self.agentName = name.isEmpty ? nil : AIAssistantRecord.Sender.clipped(name)
        self.sender = sender
    }

    @discardableResult
    public func append(to history: AIAssistantHistory) -> [AIAssistantRecord] {
        guard let sender else {
            return [history.append(outgoing: false, text: text)]
        }
        let caption = history.append(outgoing: false, text: sender.caption)
        history.update(id: caption.id) { $0.service = true }
        let question = history.append(outgoing: false, text: text, sender: sender)
        return [history.records.first(where: { $0.id == caption.id }) ?? caption, question]
    }
}
