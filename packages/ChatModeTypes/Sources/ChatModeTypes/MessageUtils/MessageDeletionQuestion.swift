import ChatPermissions
import LoomCore
import TelegramContext
import TelegramCore

extension MessageDeletion {
    public init(_ messages: [EngineRawMessage], context: any AccountContextProtocol) {
        self.init(messages, account: .init(peerId: context.peerId, limits: context.limitConfiguration, timestamp: context.timestamp))
    }

    public func question(count: Int, in chat: EngineRawPeer) -> Value {
        var question: [String: Value] = [
            "count": .int(count), "peerTitle": .string(chat.compactDisplayTitle), "peerIsUser": .bool(chat.isUser),
            "reach": .string("\(reach)"), "giveawayUntil": .null, "suggestedPostCurrency": .null,
        ]
        switch warning {
        case let .giveaway(until)?: question["giveawayUntil"] = .int(Int(until))
        case .suggestedPost(.ton)?: question["suggestedPostCurrency"] = "ton"
        case .suggestedPost(.stars)?: question["suggestedPostCurrency"] = "stars"
        case nil: break
        }
        return .record(LoomRecord(question))
    }
}
