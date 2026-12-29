import Foundation
import TelegramCore

extension SearchMessagesLocation {
    public var usesMessagesSource: Bool {
        if case .general(_, _, _, _, _, _, nil) = self { return true }
        return false
    }
    public func withUpdatedSouce(_ source: SearchControllerMessaagesSourceValue) -> SearchMessagesLocation {
        guard case let .general(_, groupId, tags, minDate, maxDate, folderId, communityId) = self else { return self }
        return .general(scope: source.scope, groupId: groupId, tags: tags, minDate: minDate, maxDate: maxDate, folderId: folderId, communityId: communityId)
    }
}

package func searchMessagePeer(_ message: EngineRawMessage, target: SearchControllerTarget, accountPeerId: EnginePeer.Id) -> (EngineRenderedPeer, EnginePeer.Id?) {
    var peer = EngineRenderedPeer(message: EngineMessage(message))
    if let group = message.peers[message.id.peerId] as? TelegramGroup, let migrationReference = group.migrationReference {
        if let channelPeer = message.peers[migrationReference.peerId] {
            peer = EngineRenderedPeer(peer: EnginePeer(channelPeer))
        }
    }
    guard case .savedMessages = target else { return (peer, nil) }
    let sourcePeerId = message.threadId.map(EnginePeer.Id.init) ?? message.sourceReference?.messageId.peerId ?? message.forwardInfo?.source?.id ?? message.forwardInfo?.author?.id ?? (message.forwardInfo == nil ? accountPeerId : EnginePeer.Id(anonymousSavedMessagesId))
    if let sourcePeer = message.peers[sourcePeerId] {
        peer = EngineRenderedPeer(peer: EnginePeer(sourcePeer))
    } else if sourcePeerId.isAnonymousSavedMessages {
        peer = EngineRenderedPeer(peer: EnginePeer(TelegramUser(id: sourcePeerId, accessHash: nil, firstName: nil, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)))
    }
    return (peer, sourcePeerId)
}

public struct AppSearchOptions: OptionSet {
    public var rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let messages = AppSearchOptions(rawValue: 1)
    public static let chats = AppSearchOptions(rawValue: 2)
}

public struct SearchTags: Hashable {
    public enum ListType: String {
        case channels
        case bots
        case globalPosts
    }
    public let messageTags: EngineMessage.Tags?
    public let peerTag: EnginePeer.Id?
    public let listType: ListType?
    public let text: String?
    public let publicPosts: Bool
    public let myMessages: Bool
    public init(messageTags: EngineMessage.Tags?, peerTag: EnginePeer.Id?, listType: ListType? = nil, text: String? = nil, publicPosts: Bool = false, myMessages: Bool = false) {
        self.messageTags = messageTags
        self.peerTag = peerTag
        self.listType = listType
        self.text = text
        self.publicPosts = publicPosts
        self.myMessages = myMessages
    }
    public var isEmpty: Bool {
        messageTags == nil && peerTag == nil && text == nil
    }
    public func scope(_ value: SearchControllerMessaagesSourceValue, allowPaidStars: Int64? = nil) -> TelegramSearchPeersScope {
        switch listType {
        case .channels: return .channels
        case .bots: return .everywhere
        case .globalPosts: return .globalPosts(allowPaidStars: allowPaidStars.flatMap(Int.init))
        case nil: return value.scope
        }
    }
    public func location(_ value: SearchControllerMessaagesSourceValue, allowPaidStars: Int64? = nil, communityId: EnginePeer.Id? = nil) -> SearchMessagesLocation {
        if let peerTag {
            return .peer(peerId: peerTag, fromId: nil, tags: messageTags, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
        }
        return .general(scope: scope(value, allowPaidStars: allowPaidStars), groupId: nil, tags: messageTags, minDate: nil, maxDate: nil, folderId: nil, communityId: communityId)
    }
}

package struct SearchScope: Equatable {
    package let query: String
    package let tags: SearchTags?
    package let approvedGlobalPostQuery: ApprovedGlobalPostQueryState?
    package let messagesSource: SearchControllerMessaagesSourceValue

    package init(query: String, tags: SearchTags?, approvedGlobalPostQuery: ApprovedGlobalPostQueryState?, messagesSource: SearchControllerMessaagesSourceValue) {
        self.query = query
        self.tags = tags
        self.approvedGlobalPostQuery = approvedGlobalPostQuery
        self.messagesSource = messagesSource
    }
}

package enum SearchPage: String {
    case results = "active"
    case recent
    case bots = "directoryBots"
    case channels = "directoryChannels"
    case posts = "globalPosts"
    case topics = "forumTopicsByIcon"
    case target = "emptyTarget"
    case nothing = "empty"

    package init(_ scope: SearchScope, target: SearchControllerTarget, options: AppSearchOptions, forumIcon: Int64? = nil) {
        let tags = scope.tags ?? SearchTags(messageTags: nil, peerTag: nil)
        switch (tags.listType, target) {
        case (_, .forum) where forumIcon != nil: self = .topics
        case (.globalPosts, _): self = .posts
        case _ where !scope.query.isEmpty || !tags.isEmpty: self = .results
        case (.channels, _): self = .channels
        case (.bots, _): self = .bots
        case (nil, .common(.root)) where options.contains(.chats): self = .recent
        case (nil, .forum), (nil, .community): self = .target
        case (nil, _): self = .nothing
        }
    }

    package func keepsRows(of shown: SearchPage?) -> Bool { self == .results && shown == .results }
}

package struct ApprovedGlobalPostQueryState: Equatable {
    package var query: String
    package var price: StarsAmount?
    package init(query: String, price: StarsAmount?) {
        self.query = query
        self.price = price
    }
}

public enum SearchControllerMessaagesSourceValue: String {
    case allChats
    case privateChats
    case groupChats
    case channels

    public var id: String { rawValue }

    public init?(id: String) {
        self.init(rawValue: id)
    }

    public var scope: TelegramSearchPeersScope {
        switch self {
        case .allChats: return .everywhere
        case .privateChats: return .privateChats
        case .groupChats: return .groups
        case .channels: return .channels
        }
    }
}

package enum SearchControllerTarget {
    case common(EnginePeerGroupId)
    case forum(EnginePeer.Id)
    case savedMessages(EnginePeer.Id)
    case community(EnginePeer.Id)
    package var isForum: Bool {
        switch self {
        case .forum, .savedMessages: return true
        case .common, .community: return false
        }
    }
}

package func canPageSearch(hasCursor: Bool, completed: Bool) -> Bool {
    hasCursor && !completed
}
