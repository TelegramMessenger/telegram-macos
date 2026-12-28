import TelegramCore

public enum PeerListMode : Equatable {
    case plain
    case folder(EngineChatList.Group)
    case filter(Int32)
    case forum(EnginePeer.Id, Bool, Bool)
    case savedMessagesChats(peerId: EnginePeer.Id)
    case community(EnginePeer.Id)

    public var isCommunity: Bool { communityId != nil }
    public var communityId: EnginePeer.Id? {
        if case let .community(id) = self { return id }
        return nil
    }

    public var isForumLike: Bool { isForum || isSavedMessages }
    public var isPlain: Bool { self == .plain || isForumLike || groupId == .archive }

    public var groupId: EngineChatList.Group {
        if case let .folder(group) = self { return group }
        return .root
    }

    public var isSavedMessages: Bool {
        if case .savedMessagesChats = self { return true }
        return false
    }

    public var isForum: Bool {
        if case .forum = self { return true }
        return false
    }

    public func drawsForumChange(hasForum: Bool, asTabs: Bool, leave: () -> Void) -> Bool {
        if isForum, !hasForum || asTabs { leave() }
        return hasForum || !isForum
    }

    public var isFullForum: Bool {
        if case .forum(_, true, _) = self { return true }
        return false
    }
}
