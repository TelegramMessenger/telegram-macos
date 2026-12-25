import Postbox
import TelegramCore

public enum NotificationSource {
    case messages([Message], PeerGroupId, MessageHistoryThreadData?)
    case reaction(Message, Peer, MessageReaction.Reaction, Int32, TelegramMediaFile?, MessageHistoryThreadData?)
    public var messages: [Message] {
        switch self {
        case let .messages(messages, _, _): return messages
        case let .reaction(message, _, _, _, _, _): return [message]
        }
    }
    public var threadData: MessageHistoryThreadData? {
        switch self {
        case let .messages(_, _, threadData): return threadData
        case let .reaction(_, _, _, _, _, threadData): return threadData
        }
    }
    var groupId: PeerGroupId? {
        switch self {
        case let .messages(_, groupId, _): return groupId
        case .reaction: return nil
        }
    }
    public func sender(of message: Message) -> Peer? {
        switch self {
        case let .reaction(_, peer, _, _, _, _): return peer
        case .messages: return message.author
        }
    }
    func shouldNotify(_ message: Message, accountPeerId: PeerId) -> Bool {
        return sender(of: message)?.id != accountPeerId || isScheduledDelivery(message)
    }
    public func shouldNotify(_ message: Message, presentation: NotificationPresentation, accountPeerId: PeerId) -> Bool {
        if message.forwardInfo?.flags.contains(.isImported) == true { return false }
        if presentation.isMuted(topic: threadData?.notificationSettings.muteState) {
            guard message.attributes.contains(where: { $0 is ConsumablePersonalMentionMessageAttribute }) else { return false }
        }
        return shouldNotify(message, accountPeerId: accountPeerId)
    }
    public func isScheduledDelivery(_ message: Message) -> Bool {
        guard case .messages = self else { return false }
        return message.flags.contains(.WasScheduled) || message.attributes.contains { $0 is OutgoingScheduleInfoMessageAttribute }
    }
    public func key(for message: Message) -> String {
        switch self {
        case let .reaction(_, peer, value, timestamp, _, _):
            return NotificationKey.reaction(message.id, author: peer.id, value: value, timestamp: timestamp)
        case .messages: return NotificationKey.message(message.id)
        }
    }
}
