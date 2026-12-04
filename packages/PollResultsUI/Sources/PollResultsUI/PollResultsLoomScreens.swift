import InputDataUI
import LoomCore
import Postbox

public enum PollResultsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("message.pollstats", bundle: .module) { context, arguments in
            let messageId: MessageId?
            if let native = arguments.native("messageId", as: MessageId.self) {
                messageId = native
            } else if let peerId = arguments.state["peerId"]?.asInt.map({ PeerId(Int64($0)) })
                ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map({ PeerId($0) }),
                      let namespace = arguments.state["namespace"]?.asInt.flatMap(Int32.init(exactly:)),
                      let id = arguments.state["id"]?.asInt.flatMap(Int32.init(exactly:)) {
                messageId = MessageId(peerId: peerId, namespace: namespace, id: id)
            } else {
                messageId = nil
            }
            guard let messageId else { return nil }
            return MessagePollStatsLoomLibrary.make(context: context, messageId: messageId)
        }
        LoomScreenRegistry.register("poll.newtodo", bundle: .module) { context, arguments in
            guard let chatInteraction = arguments.native("chatInteraction", as: (any NewPollChatInteraction).self) else {
                return nil
            }
            let source = arguments.native("source", as: NewTodoSourceType.self) ?? .create
            return NewTodoLoomLibrary.make(context: context, chatInteraction: chatInteraction, source: source)
        }
    }
}
