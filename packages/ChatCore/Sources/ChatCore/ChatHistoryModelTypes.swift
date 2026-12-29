import TelegramCore
import ChatHistoryModel
import ChatModeTypes
import TelegramContext
import TelegramTheme
import TelegramUtils

public func chatHistoryContains(_ message: EngineRawMessage, threadId: Int64?, tag: EngineHistoryViewInputTag?) -> Bool {
    if let threadId, message.threadId != threadId {
        return false
    }
    switch tag {
    case let .tag(tags):
        return message.tags.contains(tags)
    case let .customTag(customTag, regularTag):
        if let regularTag, !message.tags.contains(regularTag) {
            return false
        }
        return message.customTags.contains(customTag)
    case nil:
        return true
    }
}

public func chatHistoryCanSelect(_ message: EngineRawMessage) -> Bool {
    guard let media = message.media.first else {
        return true
    }
    if let action = media as? TelegramMediaAction {
        switch action.action {
        case .phoneCall, .conferenceCall:
            return true
        default:
            return false
        }
    }
    if let story = media as? TelegramMediaStory {
        return !story.isMention
    }
    if media is TelegramMediaExpiredContent {
        return false
    }
    return !message.hasVanishingMedia
}

public func chatHistoryDragTakes(_ message: EngineRawMessage, selecting: Bool) -> Bool {
    !selecting || !(message.media.first is TelegramMediaAction) || chatHistoryCanSelect(message)
}

public func chatHistoryKeepsReadState(peer: EngineRawPeer?, chatLocation: ChatLocation) -> Bool {
    if case .thread = chatLocation {
        return true
    }
    guard let channel = peer as? TelegramChannel else {
        return true
    }
    return channel.flags.contains(.isMonoforum) || channel.participationStatus == .member
}

extension ChatHistoryLocation {
    public var isAtUpperBound: Bool {
        switch self {
        case .Navigation(index: .upperBound, anchorIndex: .upperBound, count: _, side: _),
             .Scroll(index: .upperBound, anchorIndex: .upperBound, sourceIndex: _, scrollPosition: _, count: _, animated: _):
            return true
        default:
            return false
        }
    }

}

public final class ChatWrappedEntry : Comparable {
    public let appearance: AppearanceWrapperEntry<ChatHistoryEntry>
    public let tag: EngineHistoryViewInputTag?
    public let channelCommentButton: Bool?

    public init(appearance: AppearanceWrapperEntry<ChatHistoryEntry>, tag: EngineHistoryViewInputTag?, commentDiscussionGroupId: CachedChannelData.LinkedDiscussionPeerId?) {
        self.appearance = appearance
        self.tag = tag
        self.channelCommentButton = commentDiscussionGroupId.map {
            ChatMessageEligibility.hasChannelCommentButton(for: ChatMessageEligibility.effectiveCommentMessage(appearance.entry), discussionGroupId: $0)
        }
    }
    private init(appearance: AppearanceWrapperEntry<ChatHistoryEntry>, tag: EngineHistoryViewInputTag?, channelCommentButton: Bool?) {
        self.appearance = appearance
        self.tag = tag
        self.channelCommentButton = channelCommentButton
    }

    public func withUpdatedEntry(_ entry: ChatHistoryEntry) -> ChatWrappedEntry {
        ChatWrappedEntry(appearance: AppearanceWrapperEntry(entry: entry, appearance: appearance.appearance), tag: tag, channelCommentButton: channelCommentButton)
    }

    public var stableId: ChatHistoryEntryId { appearance.entry.stableId }
    public var entry: ChatHistoryEntry { appearance.entry }
}

public func ==(lhs:ChatWrappedEntry, rhs: ChatWrappedEntry) -> Bool {
    return lhs.appearance == rhs.appearance && lhs.tag == rhs.tag && lhs.channelCommentButton == rhs.channelCommentButton
}

public func <(lhs:ChatWrappedEntry, rhs: ChatWrappedEntry) -> Bool {
    return lhs.appearance.entry < rhs.appearance.entry
}

public func linkedDiscussionGroupId(peer: EngineRawPeer?, cachedData: EngineCachedPeerData?) -> CachedChannelData.LinkedDiscussionPeerId {
    guard let peer = peer as? TelegramChannel, let cachedData = cachedData as? CachedChannelData else {
        return .unknown
    }
    switch peer.info {
    case let .broadcast(info) where !info.flags.contains(.hasDiscussionGroup):
        return .unknown
    default:
        return cachedData.linkedDiscussionPeerId
    }
}

public final class ChatHistoryView {
    public let originalView: EngineRawMessageHistoryView?
    public let filteredEntries: [ChatWrappedEntry]
    public let theme: TelegramPresentationTheme
    public let locationInput: ChatHistoryLocationInput
    public let patchedPositions: [Int]?
    weak var patchBase: ChatHistoryView?

    public let patchedTail: Int?

    public init(originalView: EngineRawMessageHistoryView?, filteredEntries: [ChatWrappedEntry], theme: TelegramPresentationTheme, locationInput: ChatHistoryLocationInput, patch: (base: ChatHistoryView, positions: [Int])? = nil, tail: (base: ChatHistoryView, cut: Int)? = nil) {
        self.originalView = originalView
        self.filteredEntries = filteredEntries
        self.theme = theme
        self.locationInput = locationInput
        self.patchedPositions = patch?.positions
        self.patchedTail = tail?.cut
        self.patchBase = patch?.base ?? tail?.base
    }

    public func patchedTail(from base: ChatHistoryView?) -> Int? {
        guard let base, let patchedTail, patchBase === base, patchedTail <= base.filteredEntries.count, patchedTail <= filteredEntries.count else {
            return nil
        }
        return patchedTail
    }

    public func patchedPositions(from base: ChatHistoryView?) -> [Int]? {
        guard let base, let patchedPositions, patchBase === base, base.filteredEntries.count == filteredEntries.count else {
            return nil
        }
        return patchedPositions
    }
}

public struct ChatHistoryState : Equatable {
    public let isDownOfHistory:Bool
    fileprivate let replyStack:[EngineMessage.Id]
    public init (isDownOfHistory:Bool = true, replyStack:[EngineMessage.Id] = []) {
        self.isDownOfHistory = isDownOfHistory
        self.replyStack = replyStack
    }
    
    public func withUpdatedStateOfHistory(_ isDownOfHistory:Bool) -> ChatHistoryState {
        return ChatHistoryState(isDownOfHistory: isDownOfHistory, replyStack: self.replyStack)
    }
    
    public func withAddingReply(_ messageId:EngineMessage.Id) -> ChatHistoryState {
        return ChatHistoryState(isDownOfHistory: isDownOfHistory, replyStack: replyStack + [messageId])
    }
    
    public func withClearReplies() -> ChatHistoryState {
        return ChatHistoryState(isDownOfHistory: isDownOfHistory, replyStack: [])
    }
    
    public func reply() -> EngineMessage.Id? {
        return replyStack.last
    }
    
    public func withRemovingReplies(max: EngineMessage.Id) -> ChatHistoryState {
        return ChatHistoryState(isDownOfHistory: isDownOfHistory, replyStack: replyStack.filter { $0 > max })
    }
}
