import TelegramCore

public struct SearchMessagesResultState: Equatable {
    public let query: String
    public var isLoading = false
    public let messages: [EngineRawMessage]

    public init(_ query: String, _ messages: [EngineRawMessage]) {
        self.query = query
        self.messages = messages
    }

    public func containsMessage(_ message: EngineRawMessage) -> Bool {
        let id = message.id
        return messages.contains { $0 === message || ($0.id.id == id.id && $0.id == id) }
    }
}
