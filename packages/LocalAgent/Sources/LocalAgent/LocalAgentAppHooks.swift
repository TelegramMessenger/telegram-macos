import Foundation

public struct LocalAgentAppHook: Equatable {
    public enum Event: String {
        case beforeSend = "before_send"
        case beforeEdit = "before_edit"
        case beforeCaption = "before_caption"
        case beforeStoryPost = "before_story_post"
        case beforePollSend = "before_poll_send"
        case messageReceived = "message_received"
        case mentionReceived = "mention_received"
        case messageSent = "message_sent"
        case chatOpened = "chat_opened"
        case linkOpened = "link_opened"
        case callEnded = "call_ended"
        case voiceReceived = "voice_received"
        case giftReceived = "gift_received"
        case memberJoined = "member_joined"
        case downloadFinished = "download_finished"
        case reactionReceived = "reaction_received"
        case storyPosted = "story_posted"

        public var isTransform: Bool {
            return self == .beforeSend || self == .beforeEdit || self == .beforeCaption || self == .beforeStoryPost || self == .beforePollSend
        }
    }

    public static let timeout = 10

    public let id: Int
    public let event: Event
    public let title: String
    public let chats: [Int64]?
    public let created: Date?

    public init(id: Int, event: Event, title: String, chats: [Int64]?, created: Date? = nil) {
        self.id = id
        self.event = event
        self.title = title
        self.chats = chats
        self.created = created
    }

    public init?(_ object: [String: Any]) {
        guard let id = (object["id"] as? NSNumber)?.intValue, let event = (object["event"] as? String).flatMap(Event.init(rawValue:)) else {
            return nil
        }
        self.init(id: id, event: event, title: object["title"] as? String ?? "", chats: (object["chats"] as? [Any])?.compactMap { Int64("\($0)") }, created: (object["created"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) })
    }

    public func applies(to chat: Int64, kind: String? = nil) -> Bool {
        if let chats {
            return chats.contains(chat)
        }
        return (event != .messageReceived && event != .voiceReceived) || kind == "private"
    }
}

public struct LocalAgentAppHookResult: Equatable {
    public let text: String
    public let changed: Bool
    public let hooks: [Int]

    public init(text: String, changed: Bool, hooks: [Int]) {
        self.text = text
        self.changed = changed
        self.hooks = hooks
    }
}
