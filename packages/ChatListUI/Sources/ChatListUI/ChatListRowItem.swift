import ChatModeTypes
import Foundation; import PlatformServices
import FoundationUtils
import Postbox
import TelegramCore
import Foundation
import SwiftSignalKit
import InAppSettings
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaImages

import InputDataUI
import LockdownDialogs
import InlineStickerLayer
import ChatHistoryModel
import AppAnalytics
import HiddenChats
import LoomCore
import LoomUI


public enum ChatListPinnedType {
    case some
    case last
    case none
    case ad(EngineChatList.AdditionalItem)
}

struct ChatListMiniAppCaption {
    let text: String
    let size: CGSize

    init() {
        text = L.chatList.openMiniApp
        size = LoomTextMetrics.hostSize(text, font: .init(size: 13, weight: "medium"))
    }

    func button(rowHeight: CGFloat, margin: CGFloat, pinned: Bool) -> Value {
        let width = size.width + 16
        let height = size.height + 8
        let pin = theme.icons[.pinnedImage]
        let trailing = margin + 1 + (pinned ? pin.systemSize.width + 5 : 0)
        let top = floorToScreenPixels(rowHeight - margin - 1 - pin.backingSize.height / 2 - height / 2)
        return .record([
            "text": .string(text), "width": .double(width), "height": .double(height),
            "top": .double(top), "trailing": .double(trailing)
        ])
    }
}

struct ChatListMonoForumCaption {
    let text: String
    let size: CGSize

    init() {
        text = L.chatList.monoforumHolder
        size = LoomTextMetrics.hostSize(text, font: .init(size: 11))
    }

    var record: Value {
        .record(["text": .string(text), "width": .double(size.width + 4), "height": .double(size.height + 4)])
    }
}

final class ChatListMiniAppMenu {
    private final class Selection {
        let caption: String
        let word: String

        init(caption: String, word: String) {
            self.caption = caption
            self.word = word
        }
    }

    private let selections = NSMapTable<Element, Selection>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
    private let copy: (String) -> Void

    init(copy: @escaping (String) -> Void = LoomView.copyPlainText) {
        self.copy = copy
    }

    func show(key: String, text: String, in view: LoomView) {
        guard let event = view.menuInput, let button = view.element(id: "mini-app-" + key) else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        let x = point.x - view.rect(of: button).minX
        let items = makeCopyItems(for: button, caption: text, x: x)
        LoomMenuHost.present(items, event: event, for: view)
    }

    func makeCopyItems(for button: Element, caption: String, x: CGFloat) -> [ContextMenuItem] {
        let word: String?
        if let existing = selections.object(forKey: button), existing.caption == caption {
            word = existing.word
        } else {
            selections.removeObject(forKey: button)
            word = Self.word(in: caption, at: x)
            if let word {
                selections.setObject(Selection(caption: caption, word: word), forKey: button)
            }
        }
        return LoomMenuHost.copyItems(linkTitle: nil, resolved: false, translation: nil) { [copy] in
            if let word { copy(word) }
        }
    }

    private static func word(in text: String, at x: CGFloat) -> String? {
        guard let layout = TextSystem.shapeSpans(text, font: .init(size: 13, weight: "medium"), theme: .light, maxWidth: .greatestFiniteMagnitude, alignment: .center),
              let line = layout.lines.first, let origin = layout.origins.first else { return nil }
        let localX = x - origin.x
        guard localX < line.width else { return nil }
        let index = line.index(at: CGPoint(x: localX, y: 0))
        guard index >= 0, index <= layout.string.length else { return nil }
        let position = min(index, layout.string.length - 1)
        let string = layout.string
        func isWordCharacter(at position: Int) -> Bool {
            let unit = string.substring(with: NSRange(location: position, length: 1))
            let rest = unit.trimmingCharacters(in: .alphanumerics)
            return rest.isEmpty || rest == "_" || rest == "\u{FFFD}"
        }
        guard isWordCharacter(at: position) else { return string.substring(with: NSRange(location: position, length: 1)) }
        let last = string.length - 1
        var leading = position
        var trailing = position
        var range = NSRange(location: position, length: 1)
        while true {
            let atLeadingWord = isWordCharacter(at: leading)
            let atTrailingWord = isWordCharacter(at: trailing)
            if atLeadingWord && leading > 0 { leading -= 1 }
            if atTrailingWord && trailing < last { trailing += 1 }
            range.location = atLeadingWord ? leading : leading + 1
            range.length = trailing - range.location
            if trailing == last && isWordCharacter(at: trailing) { range.length += 1 }
            if (!atLeadingWord || leading == 0) && (!atTrailingWord || trailing == last) { break }
        }
        return string.substring(with: range)
    }
}



func chatListHasUnreadIncomingGramTransfer(_ messages: [Message], readState: EnginePeerReadCounters?, accountPeerId: PeerId) -> Bool {
    return messages.last.map { message in
        guard let readState, readState.count > 0, !readState.isIncomingMessageIndexRead(MessageIndex(message)) else {
            return false
        }
        return message.effectivelyIncoming(accountPeerId) && message.media.contains(where: { media in
            if let media = media as? TelegramMediaAction, case .gramTransfer = media.action {
                return true
            }
            return false
        })
    } ?? false
}

func chatListGramBadgeHidesUnreadCounter(hasGramBadge: Bool, unreadCount: Int32?) -> Bool {
    return hasGramBadge && unreadCount == 1
}

public class ChatListRowItem: ChatListRow {
    

    private var messages:[Message]
    public var message: Message? {
        return messages.first(where: { !$0.text.isEmpty }) ?? messages.first
    }
    
    public let context: any AccountContextProtocol
    public let peer:Peer?
    public let renderedPeer:EngineRenderedPeer?
    /// When set (by the community chat list), the row's context menu is replaced
    /// with a "Remove from Community" action instead of the standard chat-list menu.
    public var communityRemoveAction: (() -> Void)? = nil
    public let groupId: EngineChatList.Group
    public let forumTopicData: EngineChatList.ForumTopicData?
    public let forumTopicItems:[EngineChatList.ForumTopicData]
    
    public let chatListIndex:ChatListIndex?
    public var peerId:PeerId? {
        switch mode {
        case .savedMessages:
            return savedMessagesParentPeerId ?? context.peerId
        default:
            return renderedPeer?.peerId
        }
    }
    
    
    public var isGroup: Bool {
        return groupId != .root
    }
    
    
    public override var stableId: AnyHashable {
        switch entryId {
        case let .chatId(id, peerId, _):
            return UIChatListEntryId.chatId(id, peerId, -1)
        default:
            return entryId
        }
    }
    
    public let entryId: UIChatListEntryId
    private var savedMessagesParentPeerId: PeerId?
    
    public var isForum: Bool {
        if let peer = peer, peerIsChannelForum(peer) && !peer.displayForumAsTabs(splitState: context.layout) {
            return true
        }
        return false
    }
    public var isTopic: Bool {
        switch self.mode {
        case .topic:
            return true
        case .chat, .savedMessages:
            return false
        }
    }
    
    public var chatLocation: ChatLocation? {
        if let index = chatListIndex {
            return ChatLocation.peer(index.messageIndex.id.peerId)
        }
        return nil
    }

    public let mentionsCount: Int32?
    public let reactionsCount: Int32?
    public let pollVotesCount: Int32?
    public let hasGramBadge: Bool
    public let hasAssistantReply: Bool

    public var showsMentionSlot: Bool {
        return mentionsCount != nil || hasGramBadge
    }

    struct SearchCaptions {
        var title: String?
        var date: String?
        var author: String?
        var authorAvatar: String?
        var forum: String?
        var preview: ChatListPreviewText?
        var dateWidth: CGFloat = 0
        var titleHeight: CGFloat = 0
    }

    private(set) var searchCaptions: SearchCaptions?

    public private(set) var readState:EnginePeerReadCounters?
    
    
    
    private var badgeWidth: CGFloat? = nil

    private let _animateArchive:Atomic<Bool> = Atomic(value: false)
    
    public var animateArchive:Bool {
        return _animateArchive.swap(false)
    }
    
    public let filter: ChatListFilter
    public let splitState: SplitViewState
    
    public var isCollapsed: Bool {
        if let hideStatus = hideStatus {
            switch hideStatus {
            case .collapsed:
                return context.layout != .minimisize
            default:
                return false
            }
        }
        return false
    }
    
    
    var usesCompactLayout: Bool { context.layout == .minimisize }

    public var canCloseTopic: Bool {
        guard case let .topic(threadId, data) = mode, let peer = peer as? TelegramChannel else { return false }
        return ForumTopicActionPermissions(threadId: threadId, ownedByMe: data.isOwnedByMe,
                                           managesTopics: peer.hasPermission(.manageTopics), deletesMessages: peer.hasPermission(.deleteAllMessages)).canClose
    }

    public func toggleClosedTopic() {
        guard !context.isFrozen, canCloseTopic, let peerId, let threadId = mode.threadId else { return }
        ChatListRowItem.toggleTopic(context: context, peerId: peerId, threadId: threadId, isClosed: isClosedTopic)
    }
    
    public var hasRevealState: Bool {
        return canArchive || (groupId != .root && !isCollapsed)
    }
    
    public var canArchive: Bool {
        if groupId != .root {
            return false
        }
        if mode.savedMessages {
            return false
        }
        if context.peerId == peerId {
            return false
        }
        if case .ad = pinnedType {
            return false
        }
        if self.peer?.id == servicePeerId {
            return false
        }
        if self.peer?.id == verifyCodePeerId {
            return false
        }
        return true
    }
    
    public let associatedGroupId: EngineChatList.Group
    
    public let isMuted:Bool
    
    public var isOutMessage:Bool {
        if let message = message {
            return !message.flags.contains(.Incoming) && message.id.peerId != context.peerId
        }
        return false
    }
    public var isRead:Bool {
        switch mode {
        case let .topic(_, data):
            if let message = message {
                if data.maxOutgoingReadId >= message.id.id {
                    return true
                }
            }
        default:
            if let peer = peer as? TelegramUser {
                if let _ = peer.botInfo {
                    return !peer.flags.contains(.isSupport)
                }
                if peer.id == context.peerId {
                    return true
                }
            }
            if let peer = peer as? TelegramChannel {
                if case .broadcast = peer.info {
                    return true
                }
            }
            if isForum, let message = message {
                for topic in forumTopicItems.prefix(1) {
                    if topic.maxOutgoingReadMessageId <= message.id {
                        return true
                    }
                }
                
            }
            if let readState = readState {
                if let message = message {
                    return readState.isOutgoingMessageIndexRead(MessageIndex(message))
                }
            }
        }
        
        
        return false
    }
    
    
    public var isUnreadMarked: Bool {
        if let readState = readState {
            return readState.markedUnread
        }
        return false
    }
    
    public var isSecret:Bool {
        if let renderedPeer = renderedPeer {
            return renderedPeer.peers[renderedPeer.peerId]?._asPeer() is TelegramSecretChat
        } else {
            return false
        }
    }
    
    public var isSending:Bool {
        if let message = message {
            return message.flags.contains(.Unsent)
        }
        return false
    }
    
    public let isFailed: Bool
    public let hideContent: Bool
    public let pinnedType:ChatListPinnedType
    
    

    public let hideStatus: ItemHideStatus?
    
    
    private var textLeftCutout: CGFloat = 0.0

    public init(_ initialSize:NSSize, context: any AccountContextProtocol, stableId: UIChatListEntryId, pinnedType: ChatListPinnedType, groupId: EngineChatList.Group, messages: [Message], unreadCount: Int, animateGroup: Bool = false, hideStatus: ItemHideStatus = .normal, hasFailed: Bool = false, filter: ChatListFilter = .allChats, appearMode: PeerListState.AppearMode = .normal, hideContent: Bool = false, openStory: @escaping(StoryInitialIndex?, Bool, Bool)->Void = { _, _, _ in }, storyState: EngineStorySubscriptions? = nil) {
        self.groupId = groupId
        self.peer = nil
        self.mode = .chat
        self.messages = messages
        self.chatListIndex = nil
        self.context = context
        self.mentionsCount = nil
        self.reactionsCount = nil
        self.pollVotesCount = nil
        self.hasGramBadge = false
        self.hasAssistantReply = false
        self.displayAsTopics = false
        self.openStory = openStory
        self.storyState = storyState
        self.entryId = stableId
        self.pinnedType = pinnedType
        self.splitState = context.layout
        self.renderedPeer = nil
        self.forumTopicData = nil
        self.forumTopicItems = []
        self.associatedGroupId = .root
        self.appearMode = appearMode
        self.isMuted = false
        self.hideStatus = hideStatus
        self.hideContent = hideContent
        self.miniAppCaption = nil
        self.monoforumCaption = nil
        self.filter = filter
        self.isFailed = hasFailed
        self.canPreviewChat = false
        self.titleMode = .normal
        super.init(initialSize)

        if case .hidden(true) = hideStatus {
            isAutohidden = true
        }


        _ = _animateArchive.swap(animateGroup)
        if unreadCount > 0 {
            badgeWidth = ChatListRowItem.measuredBadgeWidth("\(unreadCount)")
        }

        makeSize(initialSize.width)
    }



    public enum Mode {
        case chat
        case savedMessages(Int64)
        case topic(Int64, MessageHistoryThreadData)

        public var savedMessages: Bool {
            switch self {
            case .savedMessages:
                return true
            default:
                return false
            }
        }

        public var threadId: Int64? {
            switch self {
            case let .topic(threadId, _):
                return threadId
            case let .savedMessages(threadId):
                return threadId
            default:
                return nil
            }
        }
        public var threadData: MessageHistoryThreadData? {
            switch self {
            case let .topic(_, data):
                return data
            default:
                return nil
            }
        }
    }
    public enum TitleMode {
        case normal
        case forumInfo
    }

    public let mode: Mode
    public let titleMode: TitleMode
    public let appearMode: PeerListState.AppearMode


    public let storyState: EngineStorySubscriptions?

    public let openStory:(StoryInitialIndex?, Bool, Bool)->Void



    public let displayAsTopics: Bool



    public let canPreviewChat: Bool

    let miniAppCaption: ChatListMiniAppCaption?

    let monoforumCaption: ChatListMonoForumCaption?


    public init(_ initialSize:NSSize, context: any AccountContextProtocol, stableId: UIChatListEntryId, mode: Mode, messages: [Message], index: ChatListIndex? = nil, readState:EnginePeerReadCounters? = nil, draft:EngineChatList.Draft? = nil, pinnedType:ChatListPinnedType = .none, renderedPeer:EngineRenderedPeer, forumTopicData: EngineChatList.ForumTopicData? = nil, forumTopicItems:[EngineChatList.ForumTopicData] = [], projectsSearchCaptions: Bool = false, associatedGroupId: EngineChatList.Group = .root, isMuted:Bool = false, hasFailed: Bool = false, hasUnreadMentions: Bool = false, hasUnreadReactions: Bool = false, hasUnreadVotes: Bool = false, hasAssistantReply: Bool = false, showBadge: Bool = true, filter: ChatListFilter = .allChats, hideStatus: ItemHideStatus? = nil, titleMode: TitleMode = .normal, appearMode: PeerListState.AppearMode = .normal, hideContent: Bool = false, openStory: @escaping(StoryInitialIndex?, Bool, Bool)->Void = { _, _, _ in }, storyState: EngineStorySubscriptions? = nil, displayAsTopics: Bool = false, canPreviewChat: Bool = false, savedMessagesParentPeerId: PeerId? = nil) {
        self.savedMessagesParentPeerId = savedMessagesParentPeerId
        var draft = draft

        if let peer = renderedPeer.chatMainPeer?._asPeer() as? TelegramChannel {
            if !peer.hasPermission(.sendSomething) {
                draft = nil
            }
        }

        if let value = draft {
            if value.text.isEmpty {
                draft = nil
            }
        }

        self.mode = mode
        self.titleMode = titleMode
        self.chatListIndex = index
        self.renderedPeer = renderedPeer
        self.context = context
        self.openStory = openStory
        self.messages = messages
        self.pinnedType = pinnedType
        self.splitState = context.layout
        self.hideStatus = hideStatus
        self.forumTopicData = forumTopicData
        self.forumTopicItems = forumTopicItems
        self.storyState = storyState
        self.peer = renderedPeer.chatMainPeer?._asPeer()
        self.groupId = .root
        self.isFailed = hasFailed
        self.filter = filter
        self.displayAsTopics = displayAsTopics
        self.hideContent = hideContent
        self.appearMode = appearMode
        self.associatedGroupId = associatedGroupId
        self.searchCaptions = projectsSearchCaptions ? SearchCaptions() : nil
        self.entryId = stableId
        self.canPreviewChat = canPreviewChat

        self.hasAssistantReply = hasAssistantReply
        self.hasGramBadge = chatListHasUnreadIncomingGramTransfer(messages, readState: readState, accountPeerId: context.peerId)

        if let peer, let botInfo = peer.botInfo, botInfo.flags.contains(.hasWebApp), readState == nil || readState?.count == 0, !hasGramBadge, splitState != .minimisize {
            self.miniAppCaption = ChatListMiniAppCaption()
        } else {
            self.miniAppCaption = nil
        }

        self.monoforumCaption = peer?.isMonoForum == true ? ChatListMonoForumCaption() : nil

        self.isMuted = isMuted
        self.readState = readState

        if hasUnreadMentions && !hasGramBadge {
            self.mentionsCount = 1
        } else {
            self.mentionsCount = nil
        }

        if hasUnreadReactions && !hasGramBadge {
            self.reactionsCount = 1
        } else {
            self.reactionsCount = nil
        }
        if hasUnreadVotes && !hasGramBadge {
            self.pollVotesCount = 1
        } else {
            self.pollVotesCount = nil
        }

        super.init(initialSize)

        if case .hidden(true) = hideStatus {
            isAutohidden = true
        }

        if showBadge, !chatListGramBadgeHidesUnreadCounter(hasGramBadge: hasGramBadge, unreadCount: readState?.count) {

            if let unreadCount = readState?.count, unreadCount > 0, mentionsCount == nil || (unreadCount > 1 || mentionsCount! != unreadCount)  {

                badgeWidth = ChatListRowItem.measuredBadgeWidth("\(unreadCount)")

            } else if isUnreadMarked && mentionsCount == nil {
                badgeWidth = ChatListRowItem.measuredBadgeWidth(" ")

            }
        }

        if projectsSearchCaptions {
            prepareSearchCaptions(renderedPeer: renderedPeer, draft: draft)
        }
        makeSize(initialSize.width)
    }

    private func prepareSearchCaptions(renderedPeer: EngineRenderedPeer, draft: EngineChatList.Draft?) {
        switch mode {
        case .chat, .savedMessages:
            if case .savedMessages = mode, peer?.id == context.peerId {
                searchCaptions?.title = L.peer.myNotes
            } else if peer?.id == context.peerId {
                searchCaptions?.title = L.peer.savedMessages
            } else if peer?.isMonoForum == true {
                searchCaptions?.title = renderedPeer.chatOrMonoforumMainPeer?._asPeer().displayTitle
            } else {
                searchCaptions?.title = peer?.displayTitle
            }
        case let .topic(_, data):
            searchCaptions?.title = data.info.title
        }
        if let message = messages.first {
            let time = TimeInterval(message.timestamp) - context.timeDifference
            let date = DateUtils.string(forMessageListDate: Int32(clamping: Int64(time)))
            searchCaptions?.date = date
            searchCaptions?.dateWidth = LoomTextMetrics.hostSize(date ?? "", font: .init(size: 12), lineLimit: 1).width

            if forumTopicItems.isEmpty {
                let sender = ChatListMessageSender.resolve(message)
                let author = sender?.peer
                if let author = author, let peer = peer, peer as? TelegramUser == nil, !peer.isChannel, draft == nil {
                    if !(message.extendedMedia is TelegramMediaAction) {
                        var peerText: String = (author.id == context.account.peerId ? "\(L.chatList.you)" : author.displayTitle)

                        let topicName: String?

                        if let forumTopicData = forumTopicData, peerIsChannelForum(peer) {
                            topicName = forumTopicData.title
                        } else if peerIsChannelForum(peer), titleMode == .forumInfo, case let .topic(_, data) = mode {
                            peerText = author.compactDisplayTitle
                            topicName = data.info.title
                        } else if peer.isCommunity, let childPeer = message.peers[message.id.peerId], childPeer.id != peer.id {
                            peerText = author.compactDisplayTitle
                            topicName = childPeer.displayTitle
                        } else {
                            topicName = nil
                        }

                        if let topicName, !topicName.isEmpty { searchCaptions?.forum = topicName }
                        if author.id != context.account.peerId, !isTopic {
                            let signature = sender?.importedSignature
                            let id = signature.map { ChatListLoomRows.signatureAvatarPrefix + $0 } ?? "4.\(author.id.toInt64())"
                            searchCaptions?.authorAvatar = ChatListLoomRows.avatarEmojiPrefix + id
                        }
                        if !peerText.isEmpty || searchCaptions?.authorAvatar != nil { searchCaptions?.author = peerText }
                    }
                }

                if draft == nil, !isSecret {
                    let size = ChatListLoomRows.previewMediaSize
                    let count = chatListPreviewMedia(messages, size: size, limit: ChatListLoomRows.previewMediaLimit).count
                    if count > 0 {
                        textLeftCutout = CGFloat(count) * size.width + CGFloat(count - 1) * 2 + 5
                    }
                }
            }
        }

        if let _ = messages.first(where: { $0.storyAttribute != nil }) {
            textLeftCutout += 20
        }

        if forumTopicItems.isEmpty {
            let messageText = ChatListLockdownPreview.text(chatListPreviewText(account: context.account, for: message, messagesCount: messages.count, renderedPeer: renderedPeer, draft: draft, folder: false, applyUserName: false, isPremium: context.isPremium), message: message, draft: draft)
            let preview = messageText.previewPrefix(lines: 2).trimmed()
            if !preview.isEmpty {
                searchCaptions?.preview = preview
            }
        }
    }

    public let margin:CGFloat = 9
    
    
    public var isPinned: Bool {
        switch pinnedType {
        case .some:
            return true
        case .last:
            return true
        default:
            return false
        }
    }
    public var isClosedTopic: Bool {
        switch self.mode {
        case let .topic(_, threadData):
            return threadData.isClosed
        case .chat, .savedMessages:
            return false
        }
    }
    
    public var isAd: Bool {
        switch pinnedType {
        case .ad:
            return true
        default:
            return false
        }
    }
    
    public var titleWidth:CGFloat {
        let dateSize = searchCaptions?.dateWidth ?? 0
        
        let peer = self.renderedPeer?.chatOrMonoforumMainPeer?._asPeer() ?? self.peer
        
        var offset: CGFloat = 0
        if let peer = peer, peer.id != context.peerId, let controlSize = PremiumStatusControl.controlSize(peer, false, left: false) {
            offset += controlSize.width + 4
        }
        if let peer = peer, peer.id != context.peerId, let controlSize = PremiumStatusControl.controlSize(peer, false, left: true) {
            offset += controlSize.width + 4
        }
        if isMuted {
            offset += theme.icons[.dialogMuteImage].backingSize.width + 4
        }
        if isSecret {
            offset += 10
        }
        
        if let monoforumCaption {
            offset += monoforumCaption.size.width + 10
        }
        
        offset += (leftInset - 20)
        
        if appearMode == .short {
            offset += 20
        }

        if isClosedTopic {
            offset += 10
        }
        offset += 5
        return max(200, width) - margin * 3 - dateSize - (isOutMessage ? isRead ? 20 : 12 : 0) - offset
    }
    
    private static func measuredBadgeWidth(_ text: String) -> CGFloat {
        let size = LoomCoreTextBackend.LabelLayout(.init(text, font: .medium(.small)), truncation: .middle).size
        return max(size.width + 8, size.height + 7)
    }

    public var chatNameWidth:CGFloat {
        var w:CGFloat = 0
        if let badgeWidth {
            w += badgeWidth + 5
        }
        if showsMentionSlot {
            w += 24
        }
        if let _ = reactionsCount {
            w += 24
        }
        if let _ = pollVotesCount {
            w += 24
        }
        if hasAssistantReply {
            w += 24
        }
        w += (leftInset - 20)
        
        return max(200, width) - margin * 3 - w - (isOutMessage ? isRead ? 20 : 12 : 0)
    }
    
    public var messageWidth:CGFloat {
        var w: CGFloat = 0
        if let badgeWidth {
            w += badgeWidth + 5
        }
        if showsMentionSlot {
            w += 24
        }
        if let _ = reactionsCount {
            w += 24
        }
        if hasAssistantReply {
            w += 24
        }
        if isPinned && badgeWidth == nil {
            w += 20
        }
        
        if let miniAppCaption {
            w += miniAppCaption.size.width + 28
        }
        
        w += (leftInset - 20)
        
        return (max(200, width) - margin * 3) - w - (searchCaptions?.author != nil ? textLeftCutout : 0)
    }
    
    public var leftInset:CGFloat {
        switch mode {
        case .chat, .savedMessages:
            return 50 + (10 * 2.0)
        case .topic:
            if titleMode == .forumInfo {
                return 50 + (10 * 2.0)
            } else {
                if appearMode == .short {
                    return 35
                } else {
                    return 30 + (10 * 2.0)
                }
            }
        }
    }
    
    public var shouldHideContent: Bool {
        return hideContent || usesCompactLayout
    }
    
    public override func makeSize(_ width: CGFloat) {
        super.makeSize(width)
        if let title = searchCaptions?.title {
            let titleHeight = LoomTextMetrics.hostSize(title, font: .init(size: 14, weight: "medium"), maxWidth: max(1, titleWidth), lineLimit: 1).height
            searchCaptions?.titleHeight = titleHeight
        }
    }
    
    public func openWebApp() {
        if let peer = peer {
            AppActions.perform(.featureOpenMainMiniApp, context, .init(peer))
        }
    }
    
    
    public var owningCommunityId: PeerId? {
        return (peer as? TelegramChannel)?.linkedCommunityId
    }

    public func openCommunityPreview() {
        if let communityId = owningCommunityId {
            AppActions.perform(.featureShowCommunityView, context, communityId)
        }
    }

    
    public var markAsUnread: Bool {
        return !isSecret && !isUnreadMarked && badgeWidth == nil && !showsMentionSlot && !self.mode.savedMessages && peer?.isForumOrMonoForum != true
    }
    
    public func collapseOrExpandArchive() {
        ChatListRowItem.collapseOrExpandArchive(context: context)
    }
    
    public static func collapseOrExpandArchive(context: any AccountContextProtocol) {
        AppActions.perform(.chatListCollapseOrExpandArchive, context, ())
    }
    
    public func toggleHideArchive() {
        AppActions.perform(.chatListToggleHideArchive, context, ())
    }

    public static func markAsUnread(context: any AccountContextProtocol, peerId: PeerId) {
        _ = context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: true).start()
    }

    public static func markAsRead(context: any AccountContextProtocol, peerId: PeerId) {
        _ = context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: false).start()
        _ = clearPeerUnseenPersonalMessagesInteractively(account: context.account, peerId: peerId, threadId: nil).start()
    }

    public static func markTopicAsRead(context: any AccountContextProtocol, peerId: PeerId, threadId: Int64) {
        _ = context.engine.messages.markForumThreadAsRead(peerId: peerId, threadId: threadId).start()
    }

    public func toggleUnread() {
        if let peerId = peerId {
            switch mode {
            case .chat:
                _ = context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: nil).start()
            case .topic:
                break
            case .savedMessages:
                break
            }
        }
    }
    
    public func toggleMuted() {
        let peerId = renderedPeer?.chatMainPeer?.id ?? peerId
        if let peerId = peerId {
            ChatListRowItem.toggleMuted(context: context, peerId: peerId, isMuted: isMuted, threadId: self.mode.threadId, threadData: self.mode.threadData)
        }
    }
    public func delete() {
        if let peerId = peerId {
            if let signal = AppActions.perform(.chatRemoveThreadInteractively, context, (peerId, self.mode.threadId, peer?.id)) {
                _ = signal.start()
            }
        }
    }
    
    public static func toggleMuted(context: any AccountContextProtocol, peerId: PeerId, isMuted: Bool, threadId: Int64?, threadData: MessageHistoryThreadData?) {
        if isMuted {
            if let threadId, threadData?.notificationSettings.muteState == .default {
                _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: 0).start()
            } else {
                _ = context.engine.peers.togglePeerMuted(peerId: peerId, threadId: threadId).start()
            }
            return
        }
        let entries: [(String, Int32, Bool)] = [
            (L.chatList.mute1Hour, 60 * 60, false),
            (L.chatList.mute4Hours, 60 * 60 * 4, false),
            (L.chatList.mute8Hours, 60 * 60 * 8, false),
            (L.chatList.mute1Day, 60 * 60 * 24, false),
            (L.chatList.mute3Days, 60 * 60 * 24 * 3, false),
            (L.chatList.muteForever, Int32.max, true),
        ]
        LoomScreens.present("input.options", context: context, state: ["promptTitle": .record(["text": .string(L.peerInfo.notifications)]), "button": .record(["title": .string(L.chat.inputMute)]), "selectOne": .bool(true), "options": .list(entries.map { .record(["title": .string($0.0), "editable": .bool(true)]) }), "selection": .list(entries.map { .bool($0.2) })]) { value in
            for (picked, entry) in zip(value.asList ?? [], entries) where picked == .bool(true) {
                _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: entry.1).start()
            }
        }
    }

    public func togglePinned() {
        if let peerId = peerId {
            ChatListRowItem.togglePinned(context: context, peerId: peerId, mode: self.mode, filter: filter, associatedGroupId: associatedGroupId)
        }
    }

    public static func togglePinned(context: any AccountContextProtocol, peerId: PeerId, mode: ChatListRowItem.Mode, filter: ChatListFilter, associatedGroupId: EngineChatList.Group) {
        switch mode {
        case let .topic(threadId, _), let .savedMessages(threadId):
            toggleTopicPinned(context: context, peerId: peerId, threadId: threadId)
        case .chat:
            let location: TogglePeerChatPinnedLocation = if case .filter = filter {
                .filter(filter.folderSharingId)
            } else {
                .group(associatedGroupId._asGroup())
            }
            _ = (context.engine.peers.toggleItemPinned(location: location, itemId: .peer(peerId)) |> deliverOnMainQueue).start(next: { result in
                guard case .limitExceeded = result else { return }
                if context.isPremium {
                    LoomAppUI.ask(L.chatList.contextPinErrorNew2, ok: L.alert.ok, third: L.chatList.contextPinErrorNewSetupFolders, for: context.window) { answer in
                        if answer.third, let controller = LoomScreens.controller("settings.folders", context: context, native: ["environment": context]) as? LoomScreenHost {
                            context.bindings.rootNavigation().push(controller)
                        }
                    }
                } else if case .filter = filter {
                    AppActions.perform(.featureShowPremiumLimit, context, (.pinInFolders(.group(filter.folderSharingId)), nil))
                } else if case .archive = associatedGroupId {
                    AppActions.perform(.featureShowPremiumLimit, context, (.pinInArchive, nil))
                } else {
                    AppActions.perform(.featureShowPremiumLimit, context, (.pin, nil))
                }
            })
        }
    }
    
    public func toggleArchive() {
        ChatListRowItem.toggleArchive(context: context, associatedGroupId: associatedGroupId, peerId: peerId)
    }
    
    public static func toggleArchive(context: any AccountContextProtocol, associatedGroupId: EngineChatList.Group?, peerId: PeerId?) {
        if let peerId = peerId {
            switch associatedGroupId {
            case .root:
                AppActions.perform(.chatListSetAnimateGroupNextTransition, context, EngineChatList.Group.archive)
                _ = context.engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .archive).start()
            default:
                _ = context.engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .root).start()
            }
            LoomAppUI.success(for: context.window, seconds: 2.0)
        }
    }
    
    public static func toggleTopic(context: any AccountContextProtocol, peerId: PeerId, threadId: Int64, isClosed: Bool) {
        _ = context.engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: !isClosed).start()
    }
    
    private var analyticsMenuScreen: AnalyticsScreen {
        if self is ChatListMessageRowItem {
            return .search
        }
        switch self.mode {
        case .topic:
            return .chatForumTopics
        default:
            if self.mode.savedMessages {
                return .chatSavedChats
            } else if self.groupId == .archive {
                return .chatListArchive
            } else {
                return .chatList
            }
        }
    }
    
    var hasCustomMenu: Bool {
        return false
    }

    func loomMenu() -> Signal<ChatListRowMenu?, NoError> {
        let context = self.context
        let screen = self.analyticsMenuScreen
        let hiddenChats = HiddenChatsContext.context(for: context.account)
        let hiddenPeerId: PeerId? = self.peerId.flatMap { hiddenChats.current.privatePeerIds?.contains($0) == true ? $0 : nil }
        let plugins = ChatListRowMenuPlugins(self.peerId.flatMap { ChatListPluginHooks.menu?(context, $0) } ?? [])
        let common: [String: Value] = [
            "frozen": .bool(context.isFrozen),
            "hidden": .bool(hiddenPeerId != nil),
            "plugins": plugins.records,
        ]
        let select: (AnalyticsMenuItems.ChatListItem) -> Void = { item in
            Analytics.shared.send(AnalyticsEvents.menuSelect(chatListItem: item, screen: screen))
        }
        let opened: () -> Void = {
            Analytics.shared.send(AnalyticsEvents.menuOpen(menu: .chatListItem, screen: screen, via: .rightClick))
        }
        let shared: (Value) -> Bool = { id in
            switch ChatListRowMenu.action(id) {
            case "showInMainList":
                if let hiddenPeerId { _ = hiddenChats.unhide([hiddenPeerId]).start() }
            case "plugin":
                plugins.pick(id)
            default:
                return false
            }
            return true
        }
        if let communityRemoveAction = self.communityRemoveAction {
            var record = common
            record["kind"] = .string("community")
            return .single(ChatListRowMenu(record: .record(LoomRecord(record)), opened: opened, perform: { id in
                if !shared(id), ChatListRowMenu.action(id) == "removeFromCommunity" { communityRemoveAction() }
            }))
        }

        let peerId = self.peerId
        let effectivePeerId = self.renderedPeer?.chatMainPeer?.id ?? self.peerId
        let peer = self.peer
        let filter = self.filter
        let isMuted = self.isMuted
        let associatedGroupId = self.associatedGroupId
        let isAd = self.isAd
        let renderedPeer = self.renderedPeer
        let groupId = self.groupId
        let isPinned = self.isPinned
        let isUnread = badgeWidth != nil || showsMentionSlot || isUnreadMarked
        let threadId = self.mode.threadId
        let mode = self.mode
        let isClosedTopic = self.isClosedTopic
        let canArchive = self.canArchive
        let isSecret = self.isSecret
        let markAsUnread = self.markAsUnread
        let hideStatus = self.hideStatus

        let runCommon: (String) -> Void = { action in
            switch action {
            case "delete":
                select(.delete)
                if let peerId, let signal = AppActions.perform(.chatRemoveThreadInteractively, context, (peerId, threadId, peer?.id)) { _ = signal.start() }
            case "pin":
                select(isPinned ? .unpin : .pin)
                if let peerId { ChatListRowItem.togglePinned(context: context, peerId: peerId, mode: mode, filter: filter, associatedGroupId: associatedGroupId) }
            case "mute":
                select(isMuted ? .unmute : .mute)
                if let effectivePeerId { ChatListRowItem.toggleMuted(context: context, peerId: effectivePeerId, isMuted: isMuted, threadId: threadId, threadData: mode.threadData) }
            default:
                break
            }
        }

        if case let .topic(_, data) = mode, let channel = peer as? TelegramChannel, let threadId = threadId {
            var record = common
            record["kind"] = .string("topic")
            record["unread"] = .bool(isUnread)
            record["sensitive"] = .bool(channel.hasSensitiveContent(platform: "ios", contentSettings: context.contentSettings))
            record["pinMessages"] = .bool(channel.hasPermission(.pinMessages))
            record["pinned"] = .bool(isPinned)
            record["muted"] = .bool(isMuted)
            record["general"] = .bool(threadId == 1)
            record["manageTopics"] = .bool(channel.hasPermission(.manageTopics))
            record["deleteMessages"] = .bool(channel.hasPermission(.deleteAllMessages))
            record["ownedByMe"] = .bool(data.isOwnedByMe)
            record["generalHidden"] = .bool(data.isHidden)
            record["closed"] = .bool(isClosedTopic)
            return .single(ChatListRowMenu(record: .record(LoomRecord(record)), opened: opened, perform: { id in
                guard !shared(id) else { return }
                switch ChatListRowMenu.action(id) {
                case "read":
                    select(.markRead)
                    ChatListRowItem.markTopicAsRead(context: context, peerId: channel.id, threadId: threadId)
                case "preview":
                    ChatListRowItem.previewTopic(peerId: channel.id, threadId: threadId, context: context)
                case "generalHidden":
                    _ = context.engine.peers.setForumChannelTopicHidden(id: channel.id, threadId: threadId, isHidden: !data.isHidden).start()
                case "closeTopic":
                    ChatListRowItem.toggleTopic(context: context, peerId: channel.id, threadId: threadId, isClosed: isClosedTopic)
                case let action:
                    runCommon(action)
                }
            }))
        }

        let cachedData: Signal<CachedPeerData?, NoError> = peerId.map { getCachedDataView(peerId: $0, postbox: context.account.postbox) } ?? .single(nil)
        let soundsDataSignal = combineLatest(
            queue: .mainQueue(),
            appNotificationSettings(accountManager: context.sharedContext.accountManager),
            context.engine.peers.notificationSoundList(),
            context.account.postbox.transaction { transaction -> TelegramPeerNotificationSettings? in
                peerId.flatMap { transaction.getPeerNotificationSettings(id: $0) as? TelegramPeerNotificationSettings }
            }
        )
        let isArchivedSignal: Signal<Bool, NoError> = peerId.map { peerId in
            context.account.postbox.transaction { $0.getPeerChatListIndex(peerId)?.0 == EngineChatList.Group.archive._asGroup() }
        } ?? .single(false)
        let folderStateSignal: Signal<(Peer, SearchPeerFolderState)?, NoError> = (peerId != nil && peerId!.namespace != Namespaces.Peer.SecretChat && !mode.savedMessages)
            ? searchPeerFolderStateSignal(peerId: peerId!, fallbackPeer: peer, context: context)
            : .single(nil)

        return combineLatest(queue: .mainQueue(), menuFolderPreferences(context.engine), cachedData, soundsDataSignal, isArchivedSignal, folderStateSignal) |> take(1) |> map { filters, cachedData, soundsData, isArchived, folderState -> ChatListRowMenu? in
            let canDeleteForAll = (cachedData as? CachedChannelData)?.flags.contains(.canDeleteHistory)
            let resolvedPeer = peerId.flatMap { renderedPeer?.peers[$0] }?._asPeer()
            let removeFilterId: Int32? = {
                if let peerId, peerId.namespace != Namespaces.Peer.SecretChat, !isAd, case .chat = mode, case let .filter(id, _, _, _) = filter { return id }
                return nil
            }()
            let appTone = soundsData.0.tone
            let savedSounds = soundsData.1?.sounds
            let selectedSound = resolveBundledNotificationSound(soundsData.2?.messageSound ?? .default, savedSounds: savedSounds)
            let folders = folderState.map { ChatListRowMenu.folderRecords(filters.list, peer: $0.0, state: $0.1, showTags: filters.showTags, files: filters.files) } ?? []
            let channel = resolvedPeer as? TelegramChannel

            var record = common
            record["kind"] = .string("chat")
            record["peer"] = .bool(peer != nil && peerId != nil && resolvedPeer != nil)
            record["peerId"] = .bool(peerId != nil)
            record["saved"] = .bool(mode.savedMessages)
            record["community"] = .bool(resolvedPeer?.isCommunity ?? false)
            record["ad"] = .bool(isAd)
            record["root"] = .bool(groupId == .root)
            record["pinned"] = .bool(isPinned)
            record["canArchive"] = .bool(canArchive)
            record["associatedRoot"] = .bool(associatedGroupId == .root)
            record["archived"] = .bool(isArchived)
            record["resolved"] = .bool(resolvedPeer != nil)
            record["resolvedSelf"] = .bool(resolvedPeer?.id == context.peerId)
            record["muted"] = .bool(isMuted)
            record["secret"] = .bool(isSecret)
            record["markAsUnread"] = .bool(markAsUnread)
            record["unread"] = .bool(isUnread)
            record["hideStatus"] = hideStatus.map { .string($0 == .collapsed ? "collapsed" : "shown") } ?? .null
            record["minimised"] = .bool(context.layout == .minimisize)
            record["removeFromFolder"] = .bool(removeFilterId != nil)
            record["user"] = .bool(peer is TelegramUser)
            record["peerKind"] = .string(resolvedPeer is TelegramGroup ? "group" : channel.map { if case .broadcast = $0.info { return "broadcast" } else { return "megagroup" } } ?? "")
            record["geo"] = .bool(channel?.flags.contains(.hasGeo) == true)
            record["publicName"] = .bool(channel?.addressName != nil)
            record["folders"] = .list(folders)
            record["sound"] = .string(ChatListRowMenu.soundId(selectedSound))
            record["cloudSounds"] = .list((savedSounds ?? []).map { sound in
                .record(["id": .string(ChatListRowMenu.soundId(.cloud(fileId: sound.file.fileId.id))), "name": sound.file.fileName.map(Value.string) ?? .null, "voice": .bool(sound.file.isVoice)])
            })
            let playSound: (PeerMessageSound) -> Void = { tone in
                let effectiveTone = tone == .default ? appTone : tone
                guard effectiveTone != .default && effectiveTone != .none else { return }
                _ = fileNameForNotificationSound(postbox: context.account.postbox, sound: effectiveTone, defaultSound: nil, list: savedSounds).start(next: { resource in
                    if let resource { SoundEffectPlay.play(postbox: context.account.postbox, resource: resource) }
                })
            }
            return ChatListRowMenu(record: .record(LoomRecord(record)), opened: opened, perform: { id in
                guard !shared(id) else { return }
                switch ChatListRowMenu.action(id) {
                case "openInWindow":
                    if let peerId { AppActions.perform(.chatListOpenPeerInNewWindow, context, peerId) }
                case "ungroup":
                    guard let peerId else { return }
                    LoomAppUI.ask(L.chatList.ungroupChatsInfo, title: L.chatList.ungroupChats, ok: L.chatList.ungroup, for: context.window) { answer in
                        guard answer.ok else { return }
                        let disposable = MetaDisposable()
                        disposable.set(context.engine.peers.toggleCommunityCollapsedInDialogs(communityId: peerId, collapsed: false).start(error: { _ in disposable.dispose() }, completed: { disposable.dispose() }))
                    }
                case "archive":
                    select(isArchived || associatedGroupId != .root ? .unarchive : .archive)
                    if let peerId { ChatListRowItem.toggleArchive(context: context, associatedGroupId: isArchived ? .archive : associatedGroupId, peerId: peerId) }
                case "muteFor":
                    select(.mute)
                    if let effectivePeerId, let interval = ChatListRowMenu.argument(id)?.asInt {
                        _ = context.engine.peers.updatePeerMuteSetting(peerId: effectivePeerId, threadId: threadId, muteInterval: Int32(clamping: interval)).start()
                    }
                case "muteUntil":
                    select(.mute)
                    guard let effectivePeerId else { return }
                    AppActions.perform(.featureSelectDate, context, (context.window, nil, nil, .date(title: L.chatList.muteUntilTitle, doneTitle: L.chatList.muteUntilOK), nil, { date, _ in
                        _ = context.engine.peers.updatePeerMuteSetting(peerId: effectivePeerId, threadId: threadId, muteInterval: Int32(date.timeIntervalSince1970 - Date().timeIntervalSince1970)).start()
                    }, nil, nil))
                case "sound":
                    guard let peerId, let tone = ChatListRowMenu.argument(id).flatMap({ ChatListRowMenu.sound(id: $0.text) }) else { return }
                    playSound(tone)
                    _ = context.engine.peers.updatePeerNotificationSoundInteractive(peerId: peerId, threadId: threadId, sound: tone).start()
                case "unread":
                    select(.markUnread)
                    if let peerId { ChatListRowItem.markAsUnread(context: context, peerId: peerId) }
                case "read":
                    select(.markRead)
                    if let peerId { ChatListRowItem.markAsRead(context: context, peerId: peerId) }
                case "hidePromo":
                    if let peerId { AppActions.perform(.chatListHidePromoItem, context, peerId) }
                case "archiveExpand":
                    ChatListRowItem.collapseOrExpandArchive(context: context)
                case "preview":
                    guard let peerId else { return }
                    if case let .savedMessages(savedThreadId) = mode { ChatListRowItem.previewSavedChat(peerId: peerId, threadId: savedThreadId, context: context) }
                    else { ChatListRowItem.previewChat(peerId: peerId, peer: peer, context: context) }
                case "folder":
                    guard let folderState, let filterId = ChatListRowMenu.argument(id)?.asInt,
                          let folder = filters.list.first(where: { $0.folderSharingId == filterId }) else { return }
                    let isIncluded = searchPeerFolderContains(folder, peer: folderState.0, state: folderState.1)
                    if !isIncluded { select(.addToFolder) }
                    applySearchPeerFolderClickUpdate(context: context, filterId: Int32(clamping: filterId), isIncluded: isIncluded, stateSignal: folderStateSignal)
                case "removeFromFolder":
                    if let peerId, let removeFilterId { ChatListRowItem.removePeerFromFilter(context: context, peerId: peerId, filterId: removeFilterId) }
                case "clearHistory":
                    select(.clearHistory)
                    if let mainPeer = peer, let resolvedPeer { clearHistory(context: context, peer: resolvedPeer, mainPeer: mainPeer, canDeleteForAll: canDeleteForAll, useLoomCaption: true) }
                case let action:
                    runCommon(action)
                }
            }, hover: { id in
                guard ChatListRowMenu.action(id) == "sound", let tone = ChatListRowMenu.argument(id).flatMap({ ChatListRowMenu.sound(id: $0.text) }) else { return }
                playSound(tone)
            })
        }
    }

    private static func removePeerFromFilter(context: any AccountContextProtocol, peerId: PeerId, filterId: Int32) {
        let limit = context.isPremium ? context.premiumLimits.dialog_filters_chats_limit_premium : context.premiumLimits.dialog_filters_chats_limit_default
        _ = context.engine.peers.updateChatListFiltersInteractively({ list in
            var list = list
            if let index = list.firstIndex(where: { $0.id == filterId }), var data = list[index].data {
                if data.isShared || data.categories.isEmpty {
                    _ = data.includePeers.removePeer(peerId)
                } else {
                    if !data.excludePeers.contains(peerId), data.excludePeers.count >= limit {
                        Queue.mainQueue().async {
                            LoomAppUI.info(L.chatList.filterExcludeLimitReachedNew(Int(limit)), for: context.window)
                        }
                        return list
                    }
                    _ = data.addExcludePeer(peerId: peerId)
                }
                list[index] = list[index].withUpdatedData(data)
            }
            return list
        }).start()
    }
    
    public private(set) var isAutohidden: Bool = false

    public override var height: CGFloat {
        if let hideStatus = hideStatus {
            switch hideStatus {
            case .collapsed:
                return width == 82 ? 70 : 35
            default:
                break
            }
        }
        if shouldHideContent {
            return 70
        }
        
        switch mode {
        case .chat, .savedMessages:
            return 70
        case .topic:
            return 53 + (searchCaptions?.titleHeight ?? 17)
        }
    }
    
    public func previewChat() {
        guard let peerId = peerId else {
            return
        }
        if let peer = self.peer, !peer.hasSensitiveContent(platform: "ios", contentSettings: context.contentSettings) {
            if case let .topic(threadId, _) = mode {
                ChatListRowItem.previewTopic(peerId: peerId, threadId: threadId, context: context)
            } else if case let .savedMessages(threadId) = mode {
                ChatListRowItem.previewSavedChat(peerId: peerId, threadId: threadId, context: context)
            } else {
                ChatListRowItem.previewChat(peerId: peerId, peer: peer, context: context)
            }
        }
    }
    
    public static func previewChat(peerId: PeerId, peer: Peer?, context: any AccountContextProtocol) {
        if peer?.isCommunity == true {
            AppActions.perform(.featureShowCommunityView, context, peerId)
            return
        }

        confirmLockdownChat(context: context, peerId: peerId) {
            showPreview(context: context, chatLocation: .peer(peerId), holder: nil)
        }
    }

    public static func previewSavedChat(peerId: PeerId, threadId: Int64, context: any AccountContextProtocol) {
        confirmLockdownChat(context: context, peerId: peerId) {
            showPreview(context: context, chatLocation: .makeSaved(peerId, threadId: threadId, isMonoforum: peerId != context.peerId), holder: nil)
        }
    }

    public static func previewTopic(peerId: PeerId, threadId: Int64, context: any AccountContextProtocol) {
        let threadMessageId = makeThreadIdMessageId(peerId: peerId, threadId: threadId)
        _ = (fetchAndPreloadReplyThreadInfo(context: context, subject: .groupMessage(threadMessageId), preload: false) |> take(1) |> deliverOnMainQueue).start(next: { result in
            showPreview(context: context, chatLocation: .thread(result.message), holder: result.contextHolder)
        })
    }

    private static func showPreview(context: any AccountContextProtocol, chatLocation: ChatLocation, holder: Atomic<ChatLocationContextHolder?>?) {
        guard let controller = LoomScreens.controller("chat.screen", context: context, native: ["location": chatLocation, "mode": ChatMode.preview, "holder": holder as Any]) as? LoomScreenController else { return }
        let navigation:LoomNavigationHost = LoomNavigationHost(controller, context.window)
        navigation._frameRect = NSMakeRect(0, 0, 400, 500)
        
        LoomScreens.present(navigation, for: context.window, replacesSameClass: true, ordersFront: true)
    }
    
}

extension ChatListRowItem {
    public static var dialogClock: Value {
        ["now": .int(Int(Date().timeIntervalSince1970)), "dates": LoomDateSettings.value]
    }

    public static func dialogFields(peer: Peer?, peerId: PeerId, messages: [Message], renderedPeer: EngineRenderedPeer, pinned: Bool, muted: Bool, context: any AccountContextProtocol) -> LoomRecord {
        let message = messages.first
        let content = chatListPreviewText(account: context.account, for: message, messagesCount: messages.count, renderedPeer: renderedPeer, isPremium: context.isPremium)
        let preview = ChatListLoomRows.previewText(ChatListLockdownPreview.text(content, message: message))
        let spans = ChatListLoomRows.previewSpans(preview, still: context.isLite(.emoji))
        var text = preview.text
        if case let .spans(parsed) = spans { text = parsed.string }
        let user = peer as? TelegramUser
        return [
            "id": .string(String(peerId.toInt64())), "title": .string(peer?.displayTitle ?? ""),
            "avatar": .string(LoomPeerAvatars.name(peerId)), "isSelf": .bool(peer?.id == context.peerId),
            "anonymous": .bool(peer?.id.isAnonymousSavedMessages == true), "userPeer": .bool(user != nil),
            "deleted": .bool(user != nil && user?.firstName == nil && user?.lastName == nil),
            "threadId": message?.threadId.map { .string(String($0)) } ?? .null, "text": .string(text), "spans": spans,
            "messageDate": message.map { .int(Int(Int32(clamping: Int64(TimeInterval($0.timestamp) - context.timeDifference)))) } ?? .null,
            "pinned": .bool(pinned), "muted": .bool(muted),
        ]
    }
}
