import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import ChatHistoryModel
import ChatModeTypes
import MessageUtils
import TelegramContext
import TelegramTheme
import TelegramUtils

func chatHistoryContains(_ message: Message, threadId: Int64?, tag: HistoryViewInputTag?) -> Bool {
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

func chatHistoryCanSelect(_ message: Message) -> Bool {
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
    if message.id.peerId.namespace != Namespaces.Peer.SecretChat, message.autoclearTimeout != nil, media is TelegramMediaImage || (media.isVideoFile && !media.isInstantVideo) {
        return false
    }
    return true
}

func chatHistoryKeepsReadState(peer: Peer?, chatLocation: ChatLocation) -> Bool {
    if case .thread = chatLocation {
        return true
    }
    guard let channel = peer as? TelegramChannel else {
        return true
    }
    return channel.flags.contains(.isMonoforum) || channel.participationStatus == .member
}

func canBypassChatRestrictions(_ cachedData: CachedChannelData) -> Bool {
    guard let required = cachedData.boostsToUnrestrict, required > 0, let applied = cachedData.appliedBoosts else {
        return false
    }
    return applied >= required
}

extension ChatHistoryLocation {
    public var isAtUpperBound: Bool {
        switch self {
        case .Navigation(index: .upperBound, anchorIndex: .upperBound, count: _, side: _):
            return true
        case .Scroll(index: .upperBound, anchorIndex: .upperBound, sourceIndex: _, scrollPosition: _, count: _, animated: _):
            return true
        default:
            return false
        }
    }

}

public final class ChatWrappedEntry : Comparable, Identifiable {
    public let appearance: AppearanceWrapperEntry<ChatHistoryEntry>
    public let tag: HistoryViewInputTag?
    let channelCommentButton: Bool?

    public convenience init(appearance: AppearanceWrapperEntry<ChatHistoryEntry>, tag: HistoryViewInputTag?) {
        self.init(appearance: appearance, tag: tag, commentDiscussionGroupId: nil)
    }

    init(appearance: AppearanceWrapperEntry<ChatHistoryEntry>, tag: HistoryViewInputTag?, commentDiscussionGroupId: CachedChannelData.LinkedDiscussionPeerId?) {
        self.appearance = appearance
        self.tag = tag
        self.channelCommentButton = commentDiscussionGroupId.map {
            ChatMessageEligibility.hasChannelCommentButton(for: ChatMessageEligibility.effectiveCommentMessage(appearance.entry), discussionGroupId: $0)
        }
    }
    private init(appearance: AppearanceWrapperEntry<ChatHistoryEntry>, tag: HistoryViewInputTag?, channelCommentButton: Bool?) {
        self.appearance = appearance
        self.tag = tag
        self.channelCommentButton = channelCommentButton
    }

    func withUpdatedEntry(_ entry: ChatHistoryEntry) -> ChatWrappedEntry {
        ChatWrappedEntry(appearance: AppearanceWrapperEntry(entry: entry, appearance: appearance.appearance), tag: tag, channelCommentButton: channelCommentButton)
    }

    public var stableId: ChatHistoryEntryId {
        return appearance.entry.stableId
    }
    
    public var entry: ChatHistoryEntry {
        return appearance.entry
    }
}

public func ==(lhs:ChatWrappedEntry, rhs: ChatWrappedEntry) -> Bool {
    #if LOOM_BENCH
    ChatHistoryUpdateProbe.add(.entriesCompared)
    #endif
    return lhs.appearance == rhs.appearance && lhs.tag == rhs.tag && lhs.channelCommentButton == rhs.channelCommentButton
}

public func <(lhs:ChatWrappedEntry, rhs: ChatWrappedEntry) -> Bool {
    return lhs.appearance.entry < rhs.appearance.entry
}

func linkedDiscussionGroupId(peer: Peer?, cachedData: CachedPeerData?) -> CachedChannelData.LinkedDiscussionPeerId {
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

final class ChatHistoryView {
    let originalView: MessageHistoryView?
    let filteredEntries: [ChatWrappedEntry]
    let theme: TelegramPresentationTheme
    let locationInput: ChatHistoryLocationInput
    let patchedPositions: [Int]?
    weak var patchBase: ChatHistoryView?

    let patchedTail: Int?

    init(originalView: MessageHistoryView?, filteredEntries: [ChatWrappedEntry], theme: TelegramPresentationTheme, locationInput: ChatHistoryLocationInput, patch: (base: ChatHistoryView, positions: [Int])? = nil, tail: (base: ChatHistoryView, cut: Int)? = nil) {
        self.originalView = originalView
        self.filteredEntries = filteredEntries
        self.theme = theme
        self.locationInput = locationInput
        self.patchedPositions = patch?.positions
        self.patchedTail = tail?.cut
        self.patchBase = patch?.base ?? tail?.base
    }

    func patchedTail(from base: ChatHistoryView?) -> Int? {
        guard let base, let patchedTail, patchBase === base, patchedTail <= base.filteredEntries.count, patchedTail <= filteredEntries.count else {
            return nil
        }
        return patchedTail
    }

    func patchedPositions(from base: ChatHistoryView?) -> [Int]? {
        guard let base, let patchedPositions, patchBase === base, base.filteredEntries.count == filteredEntries.count else {
            return nil
        }
        return patchedPositions
    }
    
    deinit {
        
    }
}

enum ChatControllerViewState {
    case visible
    case progress
    //case IsNotAccessible
}

final class ChatHistoryState : Equatable {
    let isDownOfHistory:Bool
    fileprivate let replyStack:[MessageId]
    init (isDownOfHistory:Bool = true, replyStack:[MessageId] = []) {
        self.isDownOfHistory = isDownOfHistory
        self.replyStack = replyStack
    }
    
    func withUpdatedStateOfHistory(_ isDownOfHistory:Bool) -> ChatHistoryState {
        return ChatHistoryState(isDownOfHistory: isDownOfHistory, replyStack: self.replyStack)
    }
    
    func withAddingReply(_ messageId:MessageId) -> ChatHistoryState {
        var stack = replyStack
        stack.append(messageId)
        return ChatHistoryState(isDownOfHistory: isDownOfHistory, replyStack: stack)
    }
    
    func withClearReplies() -> ChatHistoryState {
        return ChatHistoryState(isDownOfHistory: isDownOfHistory, replyStack: [])
    }
    
    func reply() -> MessageId? {
        return replyStack.last
    }
    
    func withRemovingReplies(max: MessageId) -> ChatHistoryState {
        var copy = replyStack
        for i in stride(from: replyStack.count - 1, to: -1, by: -1) {
            if replyStack[i] <= max {
                copy.remove(at: i)
            }
        }
        return ChatHistoryState(isDownOfHistory: isDownOfHistory, replyStack: copy)
    }
}

func ==(lhs:ChatHistoryState, rhs:ChatHistoryState) -> Bool {
    return lhs.isDownOfHistory == rhs.isDownOfHistory && lhs.replyStack == rhs.replyStack
}
