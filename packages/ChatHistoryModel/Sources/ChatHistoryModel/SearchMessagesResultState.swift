import Postbox

public struct SearchMessagesResultState: Equatable {
    public let query: String
    public let messages: [Message]

    public init(_ query: String, _ messages: [Message]) {
        self.query = query
        self.messages = messages
    }

    public func containsMessage(_ message: Message) -> Bool {
        let id = message.id
        return messages.contains { $0 === message || ($0.id.id == id.id && $0.id == id) }
    }
}
