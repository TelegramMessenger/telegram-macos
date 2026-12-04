import Foundation
import LockdownMode

public struct LocalAgentChat: Equatable {
    public enum Kind: String {
        case user
        case bot
        case group
        case channel
        case saved
        case secret
        case service
    }

    public let id: String
    public let title: String
    public let kind: Kind
    public let username: String?
    public let unread: Int32?
    public var lastOutgoing: Bool?
    public var lastDate: Int32?

    public init(id: String, title: String, kind: Kind, username: String?, unread: Int32?) {
        self.id = id
        self.title = title
        self.kind = kind
        self.username = username
        self.unread = unread
    }

    public var isNeverAvailable: Bool {
        return kind == .secret || kind == .service
    }

    public var everyoneJSON: [String: Any] {
        var object: [String: Any] = ["id": id, "type": kind.rawValue]
        if kind == .group || kind == .channel {
            object["title"] = title
        }
        if let username {
            object["username"] = "@" + username
        }
        return object
    }

    public var json: [String: Any] {
        var object: [String: Any] = ["id": id, "title": title, "type": kind.rawValue]
        if let unread {
            object["unread"] = Int(unread)
        }
        if let username {
            object["username"] = "@" + username
        }
        if let lastOutgoing, let lastDate {
            object["last_message"] = ["from_me": lastOutgoing, "date": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(lastDate)))]
        }
        return object
    }
}

public enum LocalAgentDayEdge: Equatable {
    case message(Int32)
    case elsewhere
    case unknown
}

public struct LocalAgentHistoryPage {
    public var messages: [LocalAgentMessage]
    public var olderNotLoaded: Bool
    public var newerNotLoaded: Bool
    public var olderElsewhere: Bool

    public init(messages: [LocalAgentMessage], olderNotLoaded: Bool = false, newerNotLoaded: Bool = false, olderElsewhere: Bool = false) {
        self.messages = messages
        self.olderNotLoaded = olderNotLoaded
        self.newerNotLoaded = newerNotLoaded
        self.olderElsewhere = olderElsewhere
    }
}

public struct LocalAgentMessageDetails: Equatable {
    public var replyTo: Int32?
    public var forwardedFrom: String?
    public var reactions: String?
    public var views: Int?
    public var comments: Int?
    public var buttons: [[String]]
    public var poll: [String]
    public var hasMedia: Bool
    public var sending: Bool
    public var fromId: Int64?
    public var authorUsername: String?
    public var viaBot = false

    public init(replyTo: Int32? = nil, forwardedFrom: String? = nil, reactions: String? = nil, views: Int? = nil, buttons: [[String]] = [], poll: [String] = [], hasMedia: Bool = false, sending: Bool = false) {
        self.replyTo = replyTo
        self.forwardedFrom = forwardedFrom
        self.reactions = reactions
        self.views = views
        self.buttons = buttons
        self.poll = poll
        self.hasMedia = hasMedia
        self.sending = sending
    }
}

public struct LocalAgentMessage: Equatable {
    public let id: Int32
    public let date: Int32
    public let from: String
    public let outgoing: Bool
    public let text: String
    public let details: LocalAgentMessageDetails

    public init(id: Int32, date: Int32, from: String, outgoing: Bool, text: String, details: LocalAgentMessageDetails = LocalAgentMessageDetails()) {
        self.id = id
        self.date = date
        self.from = from
        self.outgoing = outgoing
        self.text = text
        self.details = details
    }

    public static func forEveryone(_ messages: [LocalAgentMessage]) -> [LocalAgentMessage] {
        var labels: [String: String] = [:]
        return messages.filter { !$0.details.sending }.map { message in
            var details = message.details
            details.forwardedFrom = details.forwardedFrom == nil ? nil : "someone"
            var from = "me"
            if !message.outgoing {
                if let username = details.authorUsername, !username.isEmpty {
                    from = "@" + username
                } else {
                    let key = details.fromId.map { "id:\($0)" } ?? "name:" + message.from
                    if let known = labels[key] {
                        from = known
                    } else {
                        from = "member \(labels.count + 1)"
                        labels[key] = from
                    }
                }
            }
            return LocalAgentMessage(id: message.id, date: message.date, from: from, outgoing: message.outgoing, text: message.text, details: details)
        }
    }

    public var json: [String: Any] {
        var object: [String: Any] = ["id": Int(id), "date": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(date))), "from": from, "outgoing": outgoing, "text": text]
        if let fromId = details.fromId {
            object["from_id"] = fromId
        }
        if let replyTo = details.replyTo {
            object["reply_to"] = Int(replyTo)
        }
        if let forwardedFrom = details.forwardedFrom {
            object["forwarded_from"] = forwardedFrom
        }
        if let reactions = details.reactions {
            object["reactions"] = reactions
        }
        if let views = details.views {
            object["views"] = views
        }
        if let comments = details.comments {
            object["comments"] = comments
        }
        if !details.buttons.isEmpty {
            object["buttons"] = details.buttons
        }
        if !details.poll.isEmpty {
            object["poll_options"] = details.poll
        }
        if details.hasMedia {
            object["has_media"] = true
        }
        if details.sending {
            object["sending"] = true
        }
        if details.viaBot {
            object["via_bot"] = true
        }
        return object
    }
}

public struct LocalAgentConfirmation: Equatable {
    public struct Draft: Equatable {
        public let chat: String
        public let text: String
        public var peer: Int64? = nil
        public var tool: String? = nil
        public var params: String? = nil

        public init(chat: String, text: String, peer: Int64? = nil, tool: String? = nil, params: String? = nil) {
            self.chat = chat
            self.text = text
            self.peer = peer
            self.tool = tool
            self.params = params
        }
    }

    public let title: String
    public let text: String
    public let actionTitle: String
    public var preview: AIAssistantRecord.IncomingFile? = nil
    public var draft: Draft? = nil
    public var handsOff = false
    public var lockdownCategory: LockdownMode.Category? = nil
    public var chatKey: String? = nil
    public var call: LocalAgentDeferredCall? = nil
    public var dispatched = false
}

public extension LocalAgentConfirmation {
    init(title: String, text: String, actionTitle: String) {
        self.title = title
        self.text = text
        self.actionTitle = actionTitle
    }
}

public struct LocalAgentSendOptions: Equatable {
    public var replyTo: Int32?
    public var silent: Bool
    public var scheduleAt: Int32?
    public var topic: Int64?
    public var quote: String?
    public var effect: String?
    public var noLinkPreview: Bool

    public init(replyTo: Int32? = nil, silent: Bool = false, scheduleAt: Int32? = nil, topic: Int64? = nil, quote: String? = nil, effect: String? = nil, noLinkPreview: Bool = false) {
        self.replyTo = replyTo
        self.silent = silent
        self.scheduleAt = scheduleAt
        self.topic = topic
        self.quote = quote
        self.effect = effect
        self.noLinkPreview = noLinkPreview
    }
}

public enum LocalAgentNewsFeed: String {
    case added
    case forYou = "for_you"
}

public typealias LocalAgentPost = (chat: LocalAgentChat, message: LocalAgentMessage)

public struct LocalAgentFolderRules: Equatable {
    public static let types = ["contacts", "non_contacts", "groups", "channels", "bots"]
    public static let colors = ["red", "orange", "violet", "green", "cyan", "blue", "pink"]

    public var types: [String]?
    public var excludeMuted: Bool?
    public var excludeRead: Bool?
    public var excludeArchived: Bool?
    public var emoji: String?
    public var color: String?

    public init(types: [String]? = nil, excludeMuted: Bool? = nil, excludeRead: Bool? = nil, excludeArchived: Bool? = nil, emoji: String? = nil, color: String? = nil) {
        self.types = types
        self.excludeMuted = excludeMuted
        self.excludeRead = excludeRead
        self.excludeArchived = excludeArchived
        self.emoji = emoji
        self.color = color
    }

    public var isEmpty: Bool {
        return types == nil && excludeMuted == nil && excludeRead == nil && excludeArchived == nil && emoji == nil && color == nil
    }
}

public struct LocalAgentFolder: Equatable {
    public let id: Int32
    public let title: String
    public let emoji: String?
    public let includes: [String]
    public let chats: Int
    public let color: String?

    public init(id: Int32, title: String, emoji: String?, includes: [String], chats: Int, color: String? = nil) {
        self.id = id
        self.title = title
        self.emoji = emoji
        self.includes = includes
        self.chats = chats
        self.color = color
    }

    public var json: [String: Any] {
        var object: [String: Any] = ["id": Int(id), "title": title, "chats_added": chats]
        if let emoji {
            object["emoji"] = emoji
        }
        if !includes.isEmpty {
            object["includes_all"] = includes
        }
        if let color {
            object["color"] = color
        }
        return object
    }
}

public enum LocalAgentMessageType: String, CaseIterable {
    case photo
    case video
    case file
    case link
    case voice
    case music
    case gif
    case poll
    case pinned
}

public struct LocalAgentSearchFilter: Equatable {
    public var from: LocalAgentChat?
    public var type: LocalAgentMessageType?
    public var since: Int32?
    public var until: Int32?
    public var tag: String?

    public init(from: LocalAgentChat? = nil, type: LocalAgentMessageType? = nil, since: Int32? = nil, until: Int32? = nil, tag: String? = nil) {
        self.from = from
        self.type = type
        self.since = since
        self.until = until
        self.tag = tag
    }
}

public struct LocalAgentSearchPage {
    public var results: [(chat: LocalAgentChat, message: LocalAgentMessage)]
    public var more: Bool
    public var stopped: LocalAgentSearchStop?

    public init(results: [(chat: LocalAgentChat, message: LocalAgentMessage)], more: Bool, stopped: LocalAgentSearchStop? = nil) {
        self.results = results
        self.more = more
        self.stopped = stopped
    }
}

public struct LocalAgentPerson: Equatable {
    public let chat: LocalAgentChat
    public let lastSeen: String?
    public let role: String?

    public init(chat: LocalAgentChat, lastSeen: String?, role: String? = nil) {
        self.chat = chat
        self.lastSeen = lastSeen
        self.role = role
    }

    public var json: [String: Any] {
        var object = chat.json
        object.removeValue(forKey: "unread")
        if let lastSeen {
            object["last_seen"] = lastSeen
        }
        if let role {
            object["role"] = role
        }
        return object
    }
}
