import LoomCore

extension ChatPresentationDocument {
    init(_ id: String) {
        self.init(id, bundle: ChatCoreBundle.bundle)
    }

    func value(_ handler: String, _ facts: [String: Value], slot: String) -> Value? {
        value(handler, [.record(LoomRecord(facts))], slot: slot)
    }

    func record(_ handler: String, _ facts: [String: Value] = [:], slot: String = "spec") -> LoomRecord? {
        guard case let .record(record)? = value(handler, facts, slot: slot) else { return nil }
        return record
    }

    func text(_ handler: String, _ facts: [String: Value] = [:], slot: String = "spec") -> String {
        value(handler, facts, slot: slot)?.asString ?? ""
    }

    static let actions = ChatPresentationDocument("chat.actions.texts")
    static let historyHeader = ChatPresentationDocument("chat.history.header-texts")
}
