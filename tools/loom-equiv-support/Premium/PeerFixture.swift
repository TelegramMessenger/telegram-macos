import LoomCore

protocol Peer {}

struct PeerId {
    let isAnonymousSavedMessages: Bool
}

public struct TelegramUser: Peer {
    let id: PeerId
    let firstName: String?
    let lastName: String?
    let phone: String?

    public init(firstName: String?, lastName: String? = nil, phone: String? = nil, anonymous: Bool = false) {
        self.id = PeerId(isAnonymousSavedMessages: anonymous)
        self.firstName = firstName
        self.lastName = lastName
        self.phone = phone
    }
}

public struct TelegramGroup: Peer {
    public let title: String
    public init(title: String) { self.title = title }
}

public struct TelegramChannel: Peer {
    public let title: String
    public init(title: String) { self.title = title }
}

public struct TelegramCommunity: Peer {
    public let title: String
    public init(title: String) { self.title = title }
}

public struct TelegramSecretChat: Peer {
    public init() {}
}

struct TelegramFilterCategory: Peer { let displayTitle: String? }
struct TelegramStoryRepostPeerObject: Peer { let displayTitle: String? }

public enum EnginePeer {
    case user(TelegramUser)
    case legacyGroup(TelegramGroup)
    case channel(TelegramChannel)
    case community(TelegramCommunity)
    case secretChat(TelegramSecretChat)

    func _asPeer() -> any Peer {
        switch self {
        case let .user(user): return user
        case let .legacyGroup(group): return group
        case let .channel(channel): return channel
        case let .community(community): return community
        case let .secretChat(secretChat): return secretChat
        }
    }
}

public func privacyState(peer: EnginePeer, readTime: Bool, submitted: Bool, shimmer: Bool) -> [String: Value] {
    var state = peerState(peer, readTime: readTime)
    state["submitted"] = .bool(submitted)
    state["animateShimmer"] = .bool(shimmer)
    return state
}
