import ChatCore

public extension ChatMessageAccessibility {
    struct Spoken {
        public let label: String
        public let value: String
        public let help: String?
    }

    private static let document = ChatPresentationDocument("chat.history.accessibility", bundle: .module)

    var spoken: Spoken {
        guard case let .record(record)? = Self.document.value("describe", [facts], slot: "spoken") else {
            return Spoken(label: "", value: "", help: nil)
        }
        return Spoken(label: record["label"]?.asString ?? "", value: record["value"]?.asString ?? "", help: record["help"]?.asString)
    }
}
