import Cocoa
import MessageDateFormatting
import CoreText
import TGUIKit
import Postbox
import TelegramCore
import DateUtils
import SwiftSignalKit
import InAppSettings
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import LocalAnimations
import MessageUtils
import MessageTextUtils
import SoundEffects
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import FeatureNavigation
import InputDataUI
import BasicAlerts
import LockdownDialogs
import AvatarUI
import PremiumStatusViews
import ChatHistoryModel
import ChatModeTypes
import InlineStickerLayer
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
        let caption = NSAttributedString(string: text, attributes: [.font: NSFont.medium(.text)])
        size = TextSystem.shapeAttributedText(caption, maxWidth: .greatestFiniteMagnitude, alignment: .center)?.size ?? .zero
    }

    func button(rowHeight: CGFloat, margin: CGFloat, pinned: Bool) -> Value {
        let width = size.width + 16
        let height = size.height + 8
        let pin = theme.icons.pinnedImage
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
        let caption = NSAttributedString(string: text, attributes: [.font: NSFont.normal(.small)])
        size = TextSystem.shapeAttributedText(caption, maxWidth: .greatestFiniteMagnitude, alignment: .center)?.size ?? .zero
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
        guard let event = view.menuEvent, let button = view.element(id: "mini-app-" + key) else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        let x = point.x - view.rect(of: button).minX
        let menu = ContextMenu()
        menu.addItem(makeCopyItem(for: button, caption: text, x: x))
        AppMenu.show(menu: menu, event: event, for: view)
    }

    func makeCopyItem(for button: Element, caption: String, x: CGFloat) -> ContextMenuItem {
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
        return ContextMenuItem(localizedString("Text.Copy"), handler: { [copy] in
            if let word { copy(word) }
        }, itemImage: TextView.context_copy_animation)
    }

    private static func word(in text: String, at x: CGFloat) -> String? {
        let caption = NSAttributedString(string: text, attributes: [.font: NSFont.medium(.text)])
        guard let layout = TextSystem.shapeAttributedText(caption, maxWidth: .greatestFiniteMagnitude, alignment: .center),
              let line = layout.lines.first, let origin = layout.origins.first else { return nil }
        let localX = x - origin.x
        guard localX < CTLineGetTypographicBounds(line, nil, nil, nil) else { return nil }
        let index = CTLineGetStringIndexForPosition(line, CGPoint(x: localX, y: 0))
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
    

    public struct Badge {
        public let dynamicValue: DynamicCounterTextView.Value
        public let backgroundColor: NSColor
        public let size: NSSize
        public init(dynamicValue: DynamicCounterTextView.Value, backgroundColor: NSColor, size: NSSize) {
            self.dynamicValue = dynamicValue
            self.backgroundColor = backgroundColor
            var mapped = NSMakeSize(max(CGFloat(dynamicValue.values.count) * 10 - 10 + 7, size.width + 8), size.height + 7)
            mapped = NSMakeSize(max(mapped.height,mapped.width), mapped.height)
            self.size = mapped
        }
    }
        
    private var messages:[Message]
    public var message: Message? {
        return messages.first(where: { !$0.text.isEmpty }) ?? messages.first
    }
    
    public let context: any AccountContextProtocol
    public let peer:Peer?
    public let renderedPeer:EngineRenderedPeer?
    public var communityHidden: Bool = false
    public var disableCommunityDropdown: Bool = false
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
    
    public let photo: AvatarNodeState
    
    public var isGroup: Bool {
        return groupId != .root
    }
    
    
    public override var stableId: AnyHashable {
        switch _stableId {
        case let .chatId(id, peerId, _):
            return UIChatListEntryId.chatId(id, peerId, -1)
        default:
            return _stableId
        }
    }
    
    private var _stableId: UIChatListEntryId
    private var savedMessagesParentPeerId: PeerId?
    public var entryId: UIChatListEntryId {
        return _stableId
    }
    
    public var isForum: Bool {
        if let peer = peer, TelegramUtilsHooks.shared.peerIsForum(peer) && !peer.displayForumAsTabs(splitState: context.layout) {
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
        var title: NSAttributedString?
        var date: NSAttributedString?
        var author: NSAttributedString?
        var forum: NSAttributedString?
        var preview: NSAttributedString?
        var dateWidth: CGFloat = 0
        var titleHeight: CGFloat = 0
    }

    private(set) var searchCaptions: SearchCaptions?

    private struct MeasuredCaption {
        let text: NSAttributedString
        private(set) var size = CGSize.zero

        mutating func measure(width: CGFloat) {
            size = TextSystem.shapeAttributedParagraph(text, width: width, lineLimit: 1).size
        }
    }

    private var displayCaption: NSAttributedString?
    private var measuredTitleHeight: CGFloat?
    private var dateCaptionWidth: CGFloat = 0
    private var previewCaption: NSAttributedString?
    private var authorCaption: MeasuredCaption?
    private var forumTopicCaption: MeasuredCaption?

    public private(set) var readState:EnginePeerReadCounters?
    
    
    
    private var badgeNode:BadgeNode? = nil
    private var badgeText: String?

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

    private var topicActionPermissions: ForumTopicActionPermissions? {
        guard case let .topic(threadId, data) = mode, let peer = peer as? TelegramChannel else { return nil }
        return ForumTopicActionPermissions(threadId: threadId, ownedByMe: data.isOwnedByMe, managesTopics: peer.hasPermission(.manageTopics), deletesMessages: peer.hasPermission(.deleteAllMessages))
    }

    public var canDeleteTopic: Bool { topicActionPermissions?.canDelete == true }
    public var canCloseTopic: Bool { topicActionPermissions?.canClose == true }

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
    
    public var hasUnread: Bool {
        return ctxBadgeNode != nil
    }
    
    public let isVerified: Bool
    public let isPremium: Bool
    public let isScam: Bool
    public let isFake: Bool


    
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
    
    public var isFailed: Bool {
        return self.hasFailed
    }
    
    public let hasDraft:Bool
    public let hideContent: Bool
    private let hasFailed: Bool
    public let pinnedType:ChatListPinnedType
    public let activities: [PeerListState.InputActivities.Activity]
    
    public private(set) var hasActiveGroupCall: Bool = false
    
    private var relativeDateTimer: RelativeDateUpdateTimer?

    public let hideStatus: ItemHideStatus?
    
    private var groupItems:[EngineChatList.GroupItem.Item] = []
    
    private var textLeftCutout: CGFloat = 0.0
    public let contentImageSize = CGSize(width: 16, height: 16)
    public let contentImageSpacing: CGFloat = 2.0
    public let contentImageTrailingSpace: CGFloat = 5.0
    public private(set) var contentImageSpecs: [(message: Message, media: Media, size: CGSize)] = []

    public init(_ initialSize:NSSize, context: any AccountContextProtocol, stableId: UIChatListEntryId, pinnedType: ChatListPinnedType, groupId: EngineChatList.Group, groupItems: [EngineChatList.GroupItem.Item], messages: [Message], unreadCount: Int, activities: [PeerListState.InputActivities.Activity] = [], animateGroup: Bool = false, hideStatus: ItemHideStatus = .normal, hasFailed: Bool = false, filter: ChatListFilter = .allChats, appearMode: PeerListState.AppearMode = .normal, hideContent: Bool = false, getHideProgress:(()->CGFloat?)? = nil, openStory: @escaping(StoryInitialIndex?, Bool, Bool)->Void = { _, _, _ in }, storyState: EngineStorySubscriptions? = nil, isContact: Bool = false) {
        let relativeDateReferenceTimestamp = Date().timeIntervalSince1970
        self.groupId = groupId
        self.peer = nil
        self.mode = .chat
        self.messages = messages
        self.chatListIndex = nil
        self.activities = activities
        self.context = context
        self.mentionsCount = nil
        self.reactionsCount = nil
        self.pollVotesCount = nil
        self.hasGramBadge = false
        self.hasAssistantReply = false
        self.selectedForum = nil
        self.story = nil
        self.displayAsTopics = false
        self.openStory = openStory
        self.storyState = storyState
        self._stableId = stableId
        self.pinnedType = pinnedType
        self.splitState = context.layout
        self.renderedPeer = nil
        self.forumTopicData = nil
        self.forumTopicItems = []
        self.associatedGroupId = .root
        self.appearMode = appearMode
        self.isMuted = false
        self.isContact = false
        self.getHideProgress = getHideProgress
        self.hideStatus = hideStatus
        self.autoremoveTimeout = nil
        self.groupItems = groupItems
        self.isVerified = false
        self.isPremium = false
        self.isScam = false
        self.hideContent = hideContent
        self.isFake = false
        self.miniAppCaption = nil
        self.monoforumCaption = nil
        self.filter = filter
        self.hasFailed = hasFailed
        self.folders = nil
        self.hasFolderTags = false
        self.canPreviewChat = false
        if let storyState = storyState, storyState.items.count > 0 {
            let unseenCount: Int = storyState.items.reduce(0, {
                $0 + ($1.unseenCount > 0 ? 1 : 0)
            })
            
            let hasLiveItems = storyState.items.contains(where: { $0.hasLiveItems })
            
            self.avatarStoryIndicator = .init(stats: .init(totalCount: storyState.items.count, unseenCount: unseenCount, hasUnseenCloseFriends: false, hasLiveItems: hasLiveItems), presentation: theme)
        } else {
            self.avatarStoryIndicator = nil
        }
                
        let titleText:NSMutableAttributedString = NSMutableAttributedString()
        let _ = titleText.append(string: L.chatList.archivedChats, color: theme.chatList.textColor, font: .medium(.title))
        titleText.setSelected(color: theme.colors.listSelectionText ,range: titleText.range)
        
        self.displayCaption = titleText
        
        hasDraft = false
        
    

        
        if let message = messages.first {
            let date:NSMutableAttributedString = NSMutableAttributedString()
            var time:TimeInterval = TimeInterval(message.timestamp)
            time -= context.timeDifference
            let range = date.append(string: DateUtils.string(forMessageListDate: Int32(clamping: Int64(time))), color: theme.colors.grayText, font: .normal(.short))
            date.setSelected(color: theme.colors.listSelectionGrayText,range: range)

            self.dateCaptionWidth = TextSystem.shapeAttributedParagraph(date, width: .greatestFiniteMagnitude).size.width
            
        }
        
        
        let mutedCount = unreadCount
        
        self.draft = nil
        
        photo = .ArchivedChats
        self.titleMode = .normal
        super.init(initialSize)

        setupRelativeDateTimer(relativeTo: relativeDateReferenceTimestamp)

        if case .hidden(true) = hideStatus {
            isAutohidden = true
        }


        _ = _animateArchive.swap(animateGroup)
        
        if mutedCount > 0  {
            badgeText = "\(mutedCount)"
            badgeNode = BadgeNode(.initialize(string: "\(mutedCount)", color: theme.chatList.badgeMutedTextColor, font: .medium(.small)), theme.chatList.badgeMutedBackgroundColor)

        }
        
        var messageText: NSAttributedString
        if groupItems.count == 1 {
            messageText = ChatListLockdownPreview.text(chatListText(account: context.account, for: message, messagesCount: 1, folder: true), message: message)
        } else {
            let textString = NSMutableAttributedString(string: "")
            var isFirst = true
            var wasRead: Bool = false
            for item in groupItems {
                if let chatMainPeer = item.peer.chatMainPeer?._asPeer() {
                    let peerTitle = chatMainPeer.compactDisplayTitle
                    if !peerTitle.isEmpty {
                        if isFirst {
                            isFirst = false
                        } else {
                            textString.append(.initialize(string: ", ", color: !wasRead ? theme.chatList.textColor : theme.chatList.grayTextColor, font: .normal(.text)))
                        }
                        textString.append(.initialize(string: peerTitle, color: item.isUnread ? theme.chatList.textColor : theme.chatList.grayTextColor, font: .normal(.text)))
                        wasRead = !item.isUnread
                    }
                }
            }
            messageText = textString
        }
        
        if messageText.string.isEmpty, let storyState = storyState, storyState.items.count > 0 {
            messageText = .initialize(string: L.chatList.archiveStoryCount(storyState.items.count), color: theme.chatList.grayTextColor, font: .normal(.text))
        }
        
        if let messageText = messageText.previewPrefix(lines: 2).trimmed.mutableCopy() as? NSMutableAttributedString, !messageText.string
            .isEmpty {
            self.previewCaption = messageText
        }

        _ = makeSize(initialSize.width, oldWidth: 0)
    }
    
    
    private let draft:EngineChatList.Draft?
    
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
    public let getHideProgress:(()->CGFloat?)?
    public let selectedForum: PeerId?
    public let autoremoveTimeout: Int32?
    public let isContact: Bool
    
    
    public let story: EngineChatList.StoryStats?
    public let storyState: EngineStorySubscriptions?
    public let avatarStoryIndicator: AvatarStoryIndicatorComponent?
    
    public let openStory:(StoryInitialIndex?, Bool, Bool)->Void


    public var hasLiveItems: Bool {
        return story?.hasLiveItems == true && self.peer?.id != context.peerId
    }
    
    public let displayAsTopics: Bool
    public let folders: FilterData?
    
    
    private let hasFolderTags: Bool
    
    public let canPreviewChat: Bool
    
    let miniAppCaption: ChatListMiniAppCaption?
    
    let monoforumCaption: ChatListMonoForumCaption?


    public init(_ initialSize:NSSize, context: any AccountContextProtocol, stableId: UIChatListEntryId, mode: Mode, messages: [Message], index: ChatListIndex? = nil, readState:EnginePeerReadCounters? = nil, draft:EngineChatList.Draft? = nil, pinnedType:ChatListPinnedType = .none, renderedPeer:EngineRenderedPeer, forumTopicData: EngineChatList.ForumTopicData? = nil, forumTopicItems:[EngineChatList.ForumTopicData] = [], activities: [PeerListState.InputActivities.Activity] = [], projectsSearchCaptions: Bool = false, associatedGroupId: EngineChatList.Group = .root, isMuted:Bool = false, hasFailed: Bool = false, hasUnreadMentions: Bool = false, hasUnreadReactions: Bool = false, hasUnreadVotes: Bool = false, hasAssistantReply: Bool = false, showBadge: Bool = true, filter: ChatListFilter = .allChats, hideStatus: ItemHideStatus? = nil, titleMode: TitleMode = .normal, appearMode: PeerListState.AppearMode = .normal, hideContent: Bool = false, getHideProgress:(()->CGFloat?)? = nil, selectedForum: PeerId? = nil, autoremoveTimeout: Int32? = nil, story: EngineChatList.StoryStats? = nil, openStory: @escaping(StoryInitialIndex?, Bool, Bool)->Void = { _, _, _ in }, storyState: EngineStorySubscriptions? = nil, isContact: Bool = false, displayAsTopics: Bool = false, folders: FilterData? = nil, communityCategories: [PeerId: ChatListFilterPeerCategories] = [:], canPreviewChat: Bool = false, titleOverride: String? = nil, savedMessagesParentPeerId: PeerId? = nil) {
        self.savedMessagesParentPeerId = savedMessagesParentPeerId
        let relativeDateReferenceTimestamp = Date().timeIntervalSince1970
        
        
        if !forumTopicItems.isEmpty {
            var bp = 0
            bp += 1
        }
        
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
        
        if let peer = renderedPeer.chatMainPeer?._asPeer() as? TelegramChannel, peer.flags.contains(.hasActiveVoiceChat) {
            self.hasActiveGroupCall = mode.threadId == nil
        }
        
        self.mode = mode
        self.titleMode = titleMode
        self.chatListIndex = index
        self.renderedPeer = renderedPeer
        self.context = context
        self.story = story
        self.openStory = openStory
        self.messages = messages
        self.activities = activities
        self.pinnedType = pinnedType
        self.splitState = context.layout
        self.hideStatus = hideStatus
        self.autoremoveTimeout = autoremoveTimeout
        self.getHideProgress = getHideProgress
        self.forumTopicData = forumTopicData
        self.forumTopicItems = forumTopicItems
        self.selectedForum = selectedForum
        self.storyState = storyState
        self.hasDraft = draft != nil
        self.draft = draft
        self.peer = renderedPeer.chatMainPeer?._asPeer()
        self.groupId = .root
        self.hasFailed = hasFailed
        self.filter = filter
        self.displayAsTopics = displayAsTopics
        self.hideContent = hideContent
        self.appearMode = appearMode
        self.associatedGroupId = associatedGroupId
        self.searchCaptions = projectsSearchCaptions ? SearchCaptions() : nil
        self._stableId = stableId
        self.isContact = isContact
        self.folders = folders
        self.canPreviewChat = canPreviewChat
        
        
        self.hasAssistantReply = hasAssistantReply
        self.hasGramBadge = chatListHasUnreadIncomingGramTransfer(messages, readState: readState, accountPeerId: context.peerId)

        if let peer, let botInfo = peer.botInfo, botInfo.flags.contains(.hasWebApp), readState == nil || readState?.count == 0, !hasGramBadge, splitState != .minimisize {
            self.miniAppCaption = ChatListMiniAppCaption()
        } else {
            self.miniAppCaption = nil
        }
        
        self.monoforumCaption = peer?.isMonoForum == true ? ChatListMonoForumCaption() : nil
        
        if let folders, folders.showTags, let peer, splitState != .minimisize, mode.threadData == nil {
            let peerGroupId = groupId._asGroup()
            self.hasFolderTags = folders.tabs.contains { tab in
                tab != filter && tab.data?.color != nil
                    && tab.contains(peer, groupId: peerGroupId, isRemovedFromTotalUnreadCount: isMuted, isUnread: readState?.count != 0, isContact: isContact, communityCategories: communityCategories)
            }
        } else {
            self.hasFolderTags = false
        }

        if let peer = peer {
            self.isVerified = peer.isVerified
            self.isPremium = peer.isPremium && peer.id != context.peerId
            self.isScam = peer.isScam
            self.isFake = peer.isFake
        } else {
            self.isVerified = false
            self.isScam = false
            self.isFake = false
            self.isPremium = false
        }
        
       
        self.isMuted = isMuted
        self.readState = readState
        
        if let story = story, peer?.id != context.peerId {
            self.avatarStoryIndicator = .init(stats: story, presentation: theme, isRoundedRect: peer.map { TelegramUtilsHooks.shared.peerIsForum($0) } == true)
        } else {
            self.avatarStoryIndicator = nil
        }
        
        
        let titleText:NSMutableAttributedString = NSMutableAttributedString()
        let isTopic: Bool
        switch mode {
        case .chat, .savedMessages:
            let text: String?
            if let titleOverride {
                text = titleOverride
            } else if case .savedMessages = mode, peer?.id == context.peerId {
                text = L.peer.myNotes
            } else if peer?.id == context.peerId {
                text = L.peer.savedMessages
            } else {
                if let peer = peer, peer.isMonoForum {
                    text = renderedPeer.chatOrMonoforumMainPeer?._asPeer().displayTitle
                } else {
                    text = peer?.displayTitle
                }
            }
            let _ = titleText.append(string: text, color: renderedPeer.peers[renderedPeer.peerId]?._asPeer() is TelegramSecretChat ? theme.chatList.secretChatTextColor : theme.chatList.textColor, font: .medium(.title))
            isTopic = false
        case let .topic(_, data):
            let _ = titleText.append(string: data.info.title, color: theme.chatList.textColor, font: .medium(.title))
            isTopic = true
        }
        titleText.setSelected(color: theme.colors.listSelectionText ,range: titleText.range)
        
        if projectsSearchCaptions {
            self.searchCaptions?.title = titleText
        } else {
            self.displayCaption = titleText
        }
                
        if case let .ad(item) = pinnedType {
            let sponsored:NSMutableAttributedString = NSMutableAttributedString()
            let range: NSRange
            switch item.promoInfo.content {
            case let .psa(type, _):
                range = sponsored.append(string: localizedPsa("psa.chatlist", type: type), color: theme.colors.grayText, font: .normal(.short))
            case .proxy:
                range = sponsored.append(string: L.chatList.sponsoredChannel, color: theme.colors.grayText, font: .normal(.short))
            }
            sponsored.setSelected(color: theme.colors.listSelectionGrayText, range: range)

            self.dateCaptionWidth = TextSystem.shapeAttributedParagraph(sponsored, width: .greatestFiniteMagnitude).size.width
            
        } else if let message = messages.first {
            let date:NSMutableAttributedString = NSMutableAttributedString()
            var time:TimeInterval = TimeInterval(message.timestamp)
            time -= context.timeDifference
            let range = date.append(string: DateUtils.string(forMessageListDate: Int32(clamping: Int64(time))), color: theme.colors.grayText, font: .normal(.short))
            date.setSelected(color: theme.colors.listSelectionGrayText, range: range)

            if projectsSearchCaptions {
                self.searchCaptions?.date = date
                self.searchCaptions?.dateWidth = TextSystem.shapeAttributedParagraph(date, width: .greatestFiniteMagnitude, lineLimit: 1).size.width
            } else {
                self.dateCaptionWidth = TextSystem.shapeAttributedParagraph(date, width: .greatestFiniteMagnitude).size.width
            }

            if forumTopicItems.isEmpty || hasFolderTags {
                let author = ChatListMessageSender.resolve(message)?.peer
                if let author = author, let peer = peer, peer as? TelegramUser == nil, !peer.isChannel, draft == nil {
                    if !(message.extendedMedia is TelegramMediaAction) {
                        var peerText: String = (author.id == context.account.peerId ? "\(L.chatList.you)" : author.displayTitle)
                        
                        let topicNameAttributed = NSMutableAttributedString()

                        if let forumTopicData = forumTopicData, TelegramUtilsHooks.shared.peerIsForum(peer) {
                            _ = topicNameAttributed.append(string: forumTopicData.title, color: theme.chatList.peerTextColor, font: .normal(.text))
                        } else if TelegramUtilsHooks.shared.peerIsForum(peer), titleMode == .forumInfo, case let .topic(_, data) = mode {
                            peerText = author.compactDisplayTitle
                            _ = topicNameAttributed.append(string: data.info.title, color: theme.chatList.peerTextColor, font: .normal(.text))
                        } else if peer.isCommunity, let childPeer = message.peers[message.id.peerId], childPeer.id != peer.id {
                            peerText = author.compactDisplayTitle
                            _ = topicNameAttributed.append(string: childPeer.displayTitle, color: theme.chatList.peerTextColor, font: .normal(.text))
                        }

                        if !topicNameAttributed.string.isEmpty {
                            if projectsSearchCaptions {
                                self.searchCaptions?.forum = topicNameAttributed
                            } else {
                                self.forumTopicCaption = MeasuredCaption(text: topicNameAttributed)
                            }
                        }
                        
                        let attr = NSMutableAttributedString()
                        _ = attr.append(string: peerText, color: theme.chatList.peerTextColor, font: .normal(.text))
                        
                        if author.id != context.account.peerId, !isTopic {
                            attr.insert(.embeddedAvatar(.init(author)), at: 0)
                        }
                        attr.setSelected(color: theme.colors.listSelectionGrayText, range: attr.range)

                        if !attr.string.isEmpty {
                            if projectsSearchCaptions {
                                self.searchCaptions?.author = attr
                            } else {
                                self.authorCaption = MeasuredCaption(text: attr)
                            }
                        }
                    }
                }
                
                let isSecret: Bool
                isSecret = renderedPeer.peers[renderedPeer.peerId]?._asPeer() is TelegramSecretChat
                
                if draft == nil, !isSecret, forumTopicItems.isEmpty {
                    self.contentImageSpecs = chatListPreviewMedia(messages, size: contentImageSize)
                }
            }
        }
        
        contentImageSpecs = Array(contentImageSpecs.prefix(3))
        
        for i in 0 ..< contentImageSpecs.count {
            if i != 0 {
                textLeftCutout += contentImageSpacing
            }
            textLeftCutout += contentImageSpecs[i].size.width
            if i == contentImageSpecs.count - 1 {
                textLeftCutout += contentImageTrailingSpace
            }
        }
        if let _ = messages.first(where: { $0.storyAttribute != nil }) {
            textLeftCutout += 20
        }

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
        
        let isEmpty: Bool
        
        switch mode {
        case .topic:
            isEmpty = titleMode == .normal
        case .chat, .savedMessages:
            isEmpty = false
        }
        
        let usesAccountAvatar = savedMessagesParentPeerId != nil && savedMessagesParentPeerId != context.peerId
        if let peer = peer, (peer.id != context.peerId || usesAccountAvatar) && peer.id != repliesPeerId, !peer.id.isAnonymousSavedMessages, !isEmpty {
            if peer.isMonoForum, let photoPeer = renderedPeer.chatOrMonoforumMainPeer?._asPeer() {
                self.photo = .PeerAvatar(peer, TelegramUtilsHooks.shared.peerLetters(peer), photoPeer.smallProfileImage, photoPeer.namePeerColor, nil, nil, peer.groupAccess.canManageDirect, nil)
            } else {
                self.photo = .PeerAvatar(peer, TelegramUtilsHooks.shared.peerLetters(peer), peer.smallProfileImage, peer.namePeerColor, nil, nil, peer.isForumOrMonoForum || peer.isCommunity, nil)
            }
        } else {
            self.photo = .Empty
        }
        
        super.init(initialSize)

        setupRelativeDateTimer(relativeTo: relativeDateReferenceTimestamp)

        if case .hidden(true) = hideStatus {
            isAutohidden = true
        }

        if showBadge, !chatListGramBadgeHidesUnreadCounter(hasGramBadge: hasGramBadge, unreadCount: readState?.count) {
            
            let isMuted = isMuted || (readState?.isMuted ?? false)
            let badgeTextColor = isMuted ? theme.chatList.badgeMutedTextColor : theme.chatList.badgeTextColor
            let badgeBackgroundColor = isMuted ? theme.chatList.badgeMutedBackgroundColor : theme.chatList.badgeBackgroundColor
            
            if let unreadCount = readState?.count, unreadCount > 0, mentionsCount == nil || (unreadCount > 1 || mentionsCount! != unreadCount)  {

                badgeText = "\(unreadCount)"
                badgeNode = BadgeNode(.initialize(string: "\(unreadCount)", color: badgeTextColor, font: .medium(.small)), badgeBackgroundColor)

            } else if isUnreadMarked && mentionsCount == nil {
                badgeText = " "
                badgeNode = BadgeNode(.initialize(string: " ", color: badgeTextColor, font: .medium(.small)), badgeBackgroundColor)

            }
        }
       
        
      
        if forumTopicItems.isEmpty || hasFolderTags {
            var messageText: NSAttributedString?
            if case let .ad(promo) = pinnedType, message == nil {
                switch promo.promoInfo.content {
                case let .psa(_, message):
                    if let message = message {
                        let attr = NSMutableAttributedString()
                        _ = attr.append(string: message, color: theme.colors.grayText, font: .normal(.text))
                        attr.setSelected(color: theme.colors.listSelectionGrayText, range: attr.range)
                        messageText = attr
                    }
                default:
                    break
                }
            } else {
                messageText = ChatListLockdownPreview.text(chatListText(account: context.account, for: message, messagesCount: messages.count, renderedPeer: renderedPeer, draft: draft, folder: false, applyUserName: false, isPremium: context.isPremium), message: message, draft: draft)
            }
            if let messageText = messageText?.previewPrefix(lines: 2).trimmed, !messageText.string.isEmpty {
                if projectsSearchCaptions {
                    self.searchCaptions?.preview = messageText
                } else {
                    self.previewCaption = messageText
                }
            }
        }
        
        _ = makeSize(initialSize.width, oldWidth: 0)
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
    
    public var badgeMuted: Bool {
        let isMuted = isMuted || (readState?.isMuted ?? false)

        return isMuted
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
        let dateSize = searchCaptions?.dateWidth ?? dateCaptionWidth
        
        let peer = self.renderedPeer?.chatOrMonoforumMainPeer?._asPeer() ?? self.peer
        
        var offset: CGFloat = 0
        if let peer = peer, peer.id != context.peerId, let controlSize = PremiumStatusControl.controlSize(peer, false, left: false) {
            offset += controlSize.width + 4
        }
        if let peer = peer, peer.id != context.peerId, let controlSize = PremiumStatusControl.controlSize(peer, false, left: true) {
            offset += controlSize.width + 4
        }
        if isMuted {
            offset += theme.icons.dialogMuteImage.backingSize.width + 4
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
    
    public var chatNameWidth:CGFloat {
        var w:CGFloat = 0
        if let badgeNode = badgeNode {
            w += badgeNode.size.width + 5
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
        
        if hasFolderTags, let forumTopicCaption {
            w += forumTopicCaption.size.width + 5
            w += 40
        }
        if hasFolderTags, !contentImageSpecs.isEmpty {
            w += CGFloat(contentImageSpecs.count) * 16
            w += 40
        }

        return max(200, width) - margin * 3 - w - (isOutMessage ? isRead ? 20 : 12 : 0)
    }
    
    public var messageWidth:CGFloat {
        var w: CGFloat = 0
        if let badgeNode = badgeNode {
            w += badgeNode.size.width + 5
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
        if isPinned && badgeNode == nil {
            w += 20
        }
        
        if let miniAppCaption {
            w += miniAppCaption.size.width + 28
        }
        
        w += (leftInset - 20)
        
        if hasFolderTags, let authorCaption {
            w += authorCaption.size.width + 5
        }
        if hasFolderTags, let forumTopicCaption {
            w += forumTopicCaption.size.width + 5
        }
        if hasFolderTags, !contentImageSpecs.isEmpty {
            w += CGFloat(contentImageSpecs.count) * 16
        }
        
        return (max(200, width) - margin * 3) - w - (authorCaption != nil || searchCaptions?.author != nil ? textLeftCutout : 0)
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
    
    public override func makeSize(_ width: CGFloat, oldWidth:CGFloat) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        if let title = searchCaptions?.title {
            let height = TextSystem.shapeAttributedParagraph(title, width: titleWidth, lineLimit: 1).size.height
            searchCaptions?.titleHeight = height
            return result
        }

        if case .topic = mode, let displayCaption {
            measuredTitleHeight = TextSystem.shapeAttributedParagraph(displayCaption, width: titleWidth, lineLimit: 1).size.height
        }

        if var authorCaption {
            let nameWidth = chatNameWidth
            authorCaption.measure(width: forumTopicCaption == nil ? nameWidth : nameWidth / 2 - 20)
            self.authorCaption = authorCaption
            forumTopicCaption?.measure(width: nameWidth - authorCaption.size.width - 20)
        }

        return result
    }
    
    public func openWebApp() {
        if let peer = peer {
            AppActions.perform(.featureOpenMainMiniApp, context, .init(peer))
        }
    }
    
    
    public var owningCommunityId: PeerId? {
        return (peer as? TelegramChannel)?.linkedCommunityId
    }

    public var showsCommunityDropdown: Bool {
        return owningCommunityId != nil && !disableCommunityDropdown && !isTopic
    }

    public func openCommunityPreview() {
        if let communityId = owningCommunityId {
            AppActions.perform(.featureShowCommunityView, context, communityId)
        }
    }

    
    public var markAsUnread: Bool {
        return !isSecret && !isUnreadMarked && badgeNode == nil && !showsMentionSlot && !self.mode.savedMessages && peer?.isForumOrMonoForum != true
    }

    public var canToggleUnread: Bool {
        return peer?.isForumOrMonoForum != true || badgeNode != nil || showsMentionSlot || isUnreadMarked
    }
    
    public func collapseOrExpandArchive() {
        ChatListRowItem.collapseOrExpandArchive(context: context)
    }
    
    public static func collapseOrExpandArchive(context: any AccountContextProtocol) {
        AppActions.perform(.chatListCollapseOrExpandArchive, context, ())
    }
    
    public static func toggleHideArchive(context: any AccountContextProtocol) {
        AppActions.perform(.chatListToggleHideArchive, context, ())
    }
    
    public func toggleHideArchive() {
        ChatListRowItem.toggleHideArchive(context: context)
    }

    public static func accessibilityLabel(title: String?, trust: String? = nil, unreadCount: Int32?) -> String? {
        guard var title = title, !title.isEmpty else {
            return nil
        }
        if let trust {
            title += ", " + trust
        }
        if let count = unreadCount, count > 0 {
            return title + "\n" + L.voiceOver.chatUnreadMessages(Int(count))
        }
        return title
    }

    public static func accessibilityValue(isArchive: Bool, hasMessage: Bool, incoming: Bool, author: String?, read: Bool, preview: String?) -> String? {
        let preview = preview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if isArchive {
            return preview.isEmpty ? nil : preview
        }
        guard hasMessage else {
            return L.voiceOver.chatListMessageEmpty
        }
        var parts: [String] = [incoming ? L.voiceOver.chatListMessage : L.voiceOver.chatListOutgoingMessage]
        if incoming, let author = author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
            parts.append(L.voiceOver.chatListMessageFrom(author))
        }
        if !incoming, read {
            parts.append(L.voiceOver.chatListMessageRead)
        }
        if !preview.isEmpty {
            parts.append(preview)
        }
        return parts.joined(separator: "\n")
    }

    public override var accessibilityLabel: String? {
        return ChatListRowItem.accessibilityLabel(title: (searchCaptions?.title ?? displayCaption).map(TGUIKitAccessibility.spokenText), trust: peer.flatMap { PremiumStatusControl.accessibilityTrustLabel($0) }, unreadCount: readState?.count)
    }

    public override var accessibilityValue: String? {
        let message = messages.first
        return ChatListRowItem.accessibilityValue(isArchive: isGroup, hasMessage: message != nil, incoming: message?.flags.contains(.Incoming) ?? false, author: (searchCaptions?.author ?? authorCaption?.text).map(TGUIKitAccessibility.spokenText), read: isRead, preview: (searchCaptions?.preview ?? previewCaption).map(TGUIKitAccessibility.spokenText))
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
        } else {
            var options:[ModalOptionSet] = []
            
            options.append(ModalOptionSet(title: L.chatList.mute1Hour, selected: false, editable: true))
            options.append(ModalOptionSet(title: L.chatList.mute4Hours, selected: false, editable: true))
            options.append(ModalOptionSet(title: L.chatList.mute8Hours, selected: false, editable: true))
            options.append(ModalOptionSet(title: L.chatList.mute1Day, selected: false, editable: true))
            options.append(ModalOptionSet(title: L.chatList.mute3Days, selected: false, editable: true))
            options.append(ModalOptionSet(title: L.chatList.muteForever, selected: true, editable: true))
            
            let intervals:[Int32] = [60 * 60, 60 * 60 * 4, 60 * 60 * 8, 60 * 60 * 24, 60 * 60 * 24 * 3, Int32.max]
            
            showModal(with: ModalOptionSetController(context: context, options: options, selectOne: true, actionText: (L.chat.inputMute, theme.colors.accent), title: L.peerInfo.notifications, result: { result in
                
                for (i, option) in result.enumerated() {
                    inner: switch option {
                    case .selected:
                        _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: intervals[i]).start()
                        break
                    default:
                        break inner
                    }
                }
                
            }), for: context.window)
        }
    }
    
    public func togglePinned() {
        if let peerId = peerId {
            ChatListRowItem.togglePinned(context: context, peerId: peerId, isPinned: self.isPinned, mode: self.mode, filter: filter, associatedGroupId: associatedGroupId)
        }
    }
    
    public static func togglePinned(context: any AccountContextProtocol, peerId: PeerId, isPinned: Bool, mode: ChatListRowItem.Mode, filter: ChatListFilter, associatedGroupId: EngineChatList.Group) {
        
        
        switch mode {
        case let .topic(threadId, _):
            let signal = context.engine.peers.toggleForumChannelTopicPinned(id: peerId, threadId: threadId) |> deliverOnMainQueue
            _ = signal.start(error: { error in
                switch error {
                case let .limitReached(count):
                    alert(for: context.window, info: L.chatList.contextPinErrorTopics(count))
                default:
                    alert(for: context.window, info: L.unscoped.unknownError)
                }
            })
        case let .savedMessages(threadId):
            let signal = context.engine.peers.toggleForumChannelTopicPinned(id: peerId, threadId: threadId) |> deliverOnMainQueue
            _ = signal.start(error: { error in
                switch error {
                case let .limitReached(count):
                    alert(for: context.window, info: L.chatList.contextPinErrorTopics(count))
                default:
                    alert(for: context.window, info: L.unscoped.unknownError)
                }
            })
        case .chat:
            let location: TogglePeerChatPinnedLocation
            let itemId: PinnedItemId = .peer(peerId)
            if case .filter = filter {
                location = .filter(ChatListUIHooks.shared.chatListFilterId(filter))
            } else {
                location = .group(associatedGroupId._asGroup())
            }
            let context = context
            
            _ = (context.engine.peers.toggleItemPinned(location: location, itemId: itemId) |> deliverOnMainQueue).start(next: { result in
                switch result {
                case .limitExceeded:
                    if context.isPremium {
                        verifyAlert_button(for: context.window, information: L.chatList.contextPinErrorNew2, ok: L.alert.ok, cancel: "", option: L.chatList.contextPinErrorNewSetupFolders, successHandler: { result in
                            switch result {
                            case .thrid:
                                if let controller = AppActions.perform(.chatListMakeFiltersListController, context, ()) {
                                    context.bindings.rootNavigation().push(controller)
                                }
                            default:
                                break
                            }
                        })

                    } else {
                        if case .filter = filter {
                            AppActions.perform(.featureShowPremiumLimit, context, (.pinInFolders(.group(ChatListUIHooks.shared.chatListFilterId(filter))), nil))
                        } else {
                            if case .archive = associatedGroupId {
                                AppActions.perform(.featureShowPremiumLimit, context, (.pinInArchive, nil))
                            } else {
                                AppActions.perform(.featureShowPremiumLimit, context, (.pin, nil))
                            }
                        }
                    }
                default:
                    break
                }
            })
        }
    }
    
    public func toggleArchive(unarchive: Bool = false) {
        ChatListRowItem.toggleArchive(context: context, associatedGroupId: unarchive ? .archive : associatedGroupId, peerId: peerId)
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
            _ = showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 2.0).start()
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
    
    public override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        guard !context.isFrozen else {
            return .complete()
        }
        let screen = self.analyticsMenuScreen
        let hiddenChats = HiddenChatsContext.context(for: context.account)
        let visibility = hiddenChats.current
        let hiddenPeerId: PeerId? = self.peerId.flatMap { visibility.privatePeerIds?.contains($0) == true ? $0 : nil }
        return chatListMenuItems(screen: screen) |> map { items in
            var items = items
            if let hiddenPeerId = hiddenPeerId {
                items.insert(ContextMenuItem(L.hiddenChats.showInMainList, handler: {
                    _ = hiddenChats.unhide([hiddenPeerId]).start()
                }, itemImage: MenuAnimation.menu_show.value), at: 0)
                if items.count > 1 {
                    items.insert(ContextSeparatorItem(), at: 1)
                }
            }
            if let peerId = self.peerId, let plugins = ChatListPluginHooks.menu?(self.context, peerId), !plugins.isEmpty {
                if !items.isEmpty { items.append(ContextSeparatorItem()) }
                items.append(contentsOf: plugins)
            }
            if !items.isEmpty {
                Analytics.shared.send(AnalyticsEvents.menuOpen(menu: .chatListItem, screen: screen, via: .rightClick))
            }
            return items
        }
    }
    
    private func chatListMenuItems(screen: AnalyticsScreen) -> Signal<[ContextMenuItem], NoError> {
        let select: (AnalyticsMenuItems.ChatListItem) -> Void = { item in
            Analytics.shared.send(AnalyticsEvents.menuSelect(chatListItem: item, screen: screen))
        }

        if let communityRemoveAction = self.communityRemoveAction {
            return .single([ContextMenuItem(L.chatList.removeFromCommunity, handler: communityRemoveAction, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value)])
        }
        
        _ = self.message
        let context = self.context
        let peerId = self.peerId
        let effectivePeerId = self.renderedPeer?.chatMainPeer?.id ?? self.peerId
        let peer = self.peer
        let filter = self.filter
        let isMuted = self.isMuted
        let associatedGroupId = self.associatedGroupId
        let isAd = self.isAd
        let renderedPeer = self.renderedPeer
        let canArchive = self.canArchive
        let groupId = self.groupId
        let markAsUnread = self.markAsUnread
        let isPinned = self.isPinned
        let hideStatus = hideStatus
        let isSecret = self.isSecret
        let isUnread = badgeNode != nil || showsMentionSlot || isUnreadMarked
        let threadId = self.mode.threadId
        let mode = self.mode
        let isClosedTopic = self.isClosedTopic
        _ = self.isForum
        _ = self.entryId
       
        let deleteChat:()->Void = {
            select(.delete)
            if let peerId = peerId {
                if let signal = AppActions.perform(.chatRemoveThreadInteractively, context, (peerId, threadId, peer?.id)) {
                    _ = signal.start()
                }
            }
        }
        
        let togglePin:()->Void = {
            select(isPinned ? .unpin : .pin)
            if let peerId = peerId {
                ChatListRowItem.togglePinned(context: context, peerId: peerId, isPinned: isPinned, mode: mode, filter: filter, associatedGroupId: associatedGroupId)
            }
        }
        
        let previewChat:()->Void = {
            if let peerId = peerId {
                if case let .savedMessages(threadId) = mode {
                    ChatListRowItem.previewSavedChat(peerId: peerId, threadId: threadId, context: context)
                } else {
                    ChatListRowItem.previewChat(peerId: peerId, peer: peer, context: context)
                }
            }
        }
        
        let toggleArchive:(Bool)->Void = { unarchive in
            select(unarchive || associatedGroupId != .root ? .unarchive : .archive)
            if let peerId = peerId {
                ChatListRowItem.toggleArchive(context: context, associatedGroupId: unarchive ? .archive : associatedGroupId, peerId: peerId)
            }
        }
        
        let toggleMute:()->Void = {
            select(isMuted ? .unmute : .mute)
            if let peerId = effectivePeerId {
                ChatListRowItem.toggleMuted(context: context, peerId: peerId, isMuted: isMuted, threadId: threadId, threadData: mode.threadData)
            }
        }
        let toggleTopic:()->Void = {
            if let peerId = peerId, let threadId = threadId {
                ChatListRowItem.toggleTopic(context: context, peerId: peerId, threadId: threadId, isClosed: isClosedTopic)
            }
        }
        
        if case let .topic(_, data) = self.mode, let peer = peer as? TelegramChannel, let threadId = threadId {
            
            var items:[ContextMenuItem] = []
            
            if isUnread {
                items.append(ContextMenuItem(L.chatList.contextMaskAsRead, handler: {
                    select(.markRead)
                    ChatListRowItem.markTopicAsRead(context: context, peerId: peer.id, threadId: threadId)
                }, itemImage: MenuAnimation.menu_read.value))
            }
            
            if !peer.hasSensitiveContent(platform: "ios", contentSettings: context.contentSettings) {
                items.append(ContextMenuItem(L.chatList.contextPreview, handler: {
                    ChatListRowItem.previewTopic(peerId: peer.id, threadId: threadId, context: context)
                }, itemImage: MenuAnimation.menu_eye.value))
            }

            if peer.hasPermission(.pinMessages) {
                items.append(ContextMenuItem(!isPinned ? L.chatList.contextPin : L.chatList.contextUnpin, handler: togglePin, itemImage: !isPinned ? MenuAnimation.menu_pin.value : MenuAnimation.menu_unpin.value))
            }

            
            items.append(ContextMenuItem(isMuted ? L.chatList.contextUnmute : L.chatList.contextMute, handler: toggleMute, itemImage: isMuted ? MenuAnimation.menu_unmuted.value : MenuAnimation.menu_mute.value))
                        
            if threadId == 1, peer.hasPermission(.manageTopics), let peerId = peerId {
                items.append(ContextMenuItem(data.isHidden ? L.chatList.contextUnhideGeneral : L.chatList.contextHideGeneral, handler: {
                    
                    _ = context.engine.peers.setForumChannelTopicHidden(id: peerId, threadId: threadId, isHidden: !data.isHidden).start()
                    
                }, itemImage: !data.isHidden ? MenuAnimation.menu_hide.value : MenuAnimation.menu_show.value))

            }
            
            if canCloseTopic {
                items.append(ContextMenuItem(isClosedTopic ? L.chatList.rowItemReopenTopic : L.chatList.rowItemCloseTopic, handler: toggleTopic, itemImage: !isClosedTopic ? MenuAnimation.menu_pause.value : MenuAnimation.menu_play.value))
            }
            if canDeleteTopic {
                items.append(ContextSeparatorItem())
                items.append(ContextMenuItem(L.chatList.contextDelete, handler: deleteChat, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
            }
            
           
 
            
            return .single(items)
        }
        
        let cachedData:Signal<CachedPeerData?, NoError>
        if let peerId = peerId {
            cachedData = getCachedDataView(peerId: peerId, postbox: context.account.postbox)
        } else {
            cachedData = .single(nil)
        }
        
        let soundsDataSignal = combineLatest(queue: .mainQueue(), appNotificationSettings(accountManager: context.sharedContext.accountManager), context.engine.peers.notificationSoundList(), context.account.postbox.transaction { transaction -> TelegramPeerNotificationSettings? in
            if let peerId = peerId {
                return transaction.getPeerNotificationSettings(id: peerId) as? TelegramPeerNotificationSettings
            } else {
                return nil
            }
        })
        
        

        let isArchivedSignal: Signal<Bool, NoError>
        if let peerId = peerId {
            isArchivedSignal = context.account.postbox.transaction { transaction -> Bool in
                return transaction.getPeerChatListIndex(peerId)?.0 == EngineChatList.Group.archive._asGroup()
            }
        } else {
            isArchivedSignal = .single(false)
        }

        let folderStateSignal: Signal<(Peer, SearchPeerFolderState)?, NoError>
        if let peerId = peerId, peerId.namespace != Namespaces.Peer.SecretChat, !mode.savedMessages {
            let categories: Signal<[PeerId: ChatListFilterPeerCategories], NoError> = peer is TelegramCommunity ? (communityFilterCategories(account: context.account) |> take(1)) : .single([:])
            folderStateSignal = combineLatest(context.engine.data.get(TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: peerId)), categories)
            |> mapToSignal { readCounters, communityCategories in
                return context.account.postbox.transaction { transaction -> (Peer, SearchPeerFolderState)? in
                    guard let peer = transaction.getPeer(peerId) ?? peer else {
                        return nil
                    }
                    let notificationPeerId = searchPeerNotificationPeerId(peer)
                    let settings = transaction.getPeerNotificationSettings(id: notificationPeerId)
                    let isMuted: Bool
                    if let settings = settings as? TelegramPeerNotificationSettings, case let .muted(until) = settings.muteState {
                        isMuted = until > context.timestamp
                    } else {
                        isMuted = resolvedIsRemovedFromTotalUnreadCount(globalSettings: transaction.getGlobalNotificationSettings(), peer: peer, peerSettings: settings)
                    }
                    let mentionCount = transaction.getMessageCounterStats(MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention))?.count ?? 0
                    return (peer, SearchPeerFolderState(groupId: transaction.getPeerChatListIndex(peerId)?.0 ?? transaction.getPeerChatListInclusion(peerId).groupId, isMuted: isMuted, isUnread: readCounters.isUnread, isContact: transaction.isPeerContact(peerId: notificationPeerId), hasUnreadMention: mentionCount > 0, communityCategories: communityCategories))
                }
            }
        } else {
            folderStateSignal = .single(nil)
        }

        return combineLatest(queue: .mainQueue(), chatListFilterPreferences(engine: context.engine), cachedData, soundsDataSignal, isArchivedSignal, folderStateSignal) |> take(1) |> map { filters, cachedData, soundsData, isArchived, folderState -> [ContextMenuItem] in
            
            var items:[ContextMenuItem] = []
            
            let canDeleteForAll: Bool?
            if let cachedData = cachedData as? CachedChannelData {
                canDeleteForAll = cachedData.flags.contains(.canDeleteHistory)
            } else {
                canDeleteForAll = nil
            }
            
            var headGroup: [ContextMenuItem] = []
            var zeroGroup: [ContextMenuItem] = []
            var firstGroup:[ContextMenuItem] = []
            var secondGroup:[ContextMenuItem] = []
            var thirdGroup:[ContextMenuItem] = []

           
            
            if let mainPeer = peer, let peerId = peerId, let peer = renderedPeer?.peers[peerId] {
                
                if !mode.savedMessages {
                    headGroup.append(ContextMenuItem(L.account.openInWindow, handler: {
                        AppActions.perform(.chatListOpenPeerInNewWindow, context, peerId)
                    }, itemImage: MenuAnimation.menu_open_with.value))
                }
                
                if peer._asPeer().isCommunity {
                    zeroGroup.append(ContextMenuItem(L.chatList.ungroup, handler: {
                        verifyAlert(for: context.window, header: L.chatList.ungroupChats, information: L.chatList.ungroupChatsInfo, ok: L.chatList.ungroup, successHandler: { _ in
                            let disposable = MetaDisposable()
                            disposable.set(context.engine.peers.toggleCommunityCollapsedInDialogs(communityId: peerId, collapsed: false).start(error: { _ in
                                disposable.dispose()
                            }, completed: {
                                disposable.dispose()
                            }))
                        })
                    }, itemImage: MenuAnimation.menu_expand.value))
                }

                if !isAd && groupId == .root {
                    firstGroup.append(ContextMenuItem(!isPinned ? L.chatList.contextPin : L.chatList.contextUnpin, handler: togglePin, itemImage: !isPinned ? MenuAnimation.menu_pin.value : MenuAnimation.menu_unpin.value))
                }
                
                
                
                
                if groupId == .root, (canArchive || associatedGroupId != .root) {
                    
                    
                    secondGroup.append(ContextMenuItem(associatedGroupId == .root && !isArchived ? L.chatList.swipingArchive : L.chatList.swipingUnarchive, handler: {
                        toggleArchive(isArchived)
                    }, itemImage: associatedGroupId == .root && !isArchived ? MenuAnimation.menu_archive.value : MenuAnimation.menu_unarchive.value))
                }
                
                if context.peerId != peer.id, !isAd, !mode.savedMessages {
                    let muteItem = ContextMenuItem(isMuted ? L.chatList.contextUnmute : L.chatList.contextMute, handler: toggleMute, itemImage: isMuted ? MenuAnimation.menu_unmuted.value : MenuAnimation.menu_mute.value)
                    
                    let sound: ContextMenuItem = ContextMenuItem(L.chatList.contextSound, handler: {
                        
                    }, itemImage: MenuAnimation.menu_music.value)
                    
                    let soundList = ContextMenu()
                    
                    
                    let selectedSound: PeerMessageSound
                    if let peerNotificationSettings = soundsData.2 {
                        selectedSound = peerNotificationSettings.messageSound
                    } else {
                        selectedSound = .default
                    }
                    
                    let playSound:(PeerMessageSound) -> Void = { tone in
                        let effectiveTone: PeerMessageSound
                        if tone == .default {
                            effectiveTone = soundsData.0.tone
                        } else {
                            effectiveTone = tone
                        }
                        
                        if effectiveTone != .default && effectiveTone != .none {
                            let path = fileNameForNotificationSound(postbox: context.account.postbox, sound: effectiveTone, defaultSound: nil, list: soundsData.1?.sounds)
                            
                            _ = path.start(next: { resource in
                                if let resource = resource {
                                    SoundEffectPlay.play(postbox: context.account.postbox, resource: resource)
                                }
                            })
                        }
                    }
                    
                    let updateSound:(PeerMessageSound)->Void = { tone in
                        playSound(tone)
                        _ = context.engine.peers.updatePeerNotificationSoundInteractive(peerId: peerId, threadId: threadId, sound: tone).start()

                    }
                    
                    soundList.addItem(ContextMenuItem(localizedPeerNotificationSoundString(sound: .default, default: nil, list: nil), handler: {
                        updateSound(.default)
                    }, hover: {
                        playSound(.default)
                    }, state: selectedSound == .default ? .on : nil))
                    
                    soundList.addItem(ContextMenuItem(localizedPeerNotificationSoundString(sound: .none, default: nil, list: nil), handler: {
                        updateSound(.none)
                    }, hover: {
                        playSound(.none)
                    }, state: selectedSound == .none ? .on : nil))
                    soundList.addItem(ContextSeparatorItem())
                    
                    
                    
                    if let sounds = soundsData.1 {
                        for sound in sounds.sounds {
                            let tone: PeerMessageSound = .cloud(fileId: sound.file.fileId.id)
                            soundList.addItem(ContextMenuItem(localizedPeerNotificationSoundString(sound: .cloud(fileId: sound.file.fileId.id), default: nil, list: sounds.sounds), handler: {
                                updateSound(tone)
                            }, hover: {
                                playSound(tone)
                            }, state: selectedSound == .cloud(fileId: sound.file.fileId.id) ? .on : nil))
                        }
                        if !sounds.sounds.isEmpty {
                            soundList.addItem(ContextSeparatorItem())
                        }
                    }
                    
                 
                    for i in 0 ..< 12 {
                        let sound: PeerMessageSound = .bundledModern(id: Int32(i))
                        soundList.addItem(ContextMenuItem(localizedPeerNotificationSoundString(sound: sound, default: nil, list: soundsData.1?.sounds), handler: {
                            updateSound(sound)
                        }, hover: {
                            playSound(sound)
                        }, state: selectedSound == sound ? .on : nil))
                    }
                    soundList.addItem(ContextSeparatorItem())
                    for i in 0 ..< 8 {
                        let sound: PeerMessageSound = .bundledClassic(id: Int32(i))
                        soundList.addItem(ContextMenuItem(localizedPeerNotificationSoundString(sound: sound, default: nil, list: soundsData.1?.sounds), handler: {
                            updateSound(sound)
                        }, hover: {
                            playSound(sound)
                        }, state: selectedSound == sound ? .on : nil))
                    }
                    
                    
                    sound.submenu = soundList
                    
                    
                    if !isMuted, let peerId = effectivePeerId {
                        let submenu = ContextMenu()
                        submenu.addItem(ContextMenuItem(L.chatList.mute1Hour, handler: {
                            select(.mute)
                            _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: 60 * 60 * 1).start()
                        }, itemImage: MenuAnimation.menu_mute_for_1_hour.value))
                        
                        submenu.addItem(ContextMenuItem(L.chatList.mute8Hours, handler: {
                            select(.mute)
                            _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: 60 * 60 * 8).start()
                        }, itemImage: MenuAnimation.menu_mute_for_1_hour.value))
                        
                        submenu.addItem(ContextMenuItem(L.chatList.mute3Days, handler: {
                            select(.mute)
                            _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: 60 * 60 * 24 * 3).start()
                        }, itemImage: MenuAnimation.menu_mute_for_2_days.value))
                        
                        submenu.addItem(ContextSeparatorItem())
                        
                        submenu.addItem(ContextMenuItem(L.chatList.muteUntil, handler: {
                            select(.mute)
                            AppActions.perform(.featureSelectDate, context, (context.window, nil, nil, .date(title: L.chatList.muteUntilTitle, doneTitle: L.chatList.muteUntilOK), nil, { date, _ in
                                _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: Int32(date.timeIntervalSince1970 - Date().timeIntervalSince1970)).start()
                            }, nil, nil))
                        }, itemImage: MenuAnimation.menu_schedule_message.value))
                        
                        submenu.addItem(ContextMenuItem(L.chatList.muteForever, handler: {
                            select(.mute)
                            _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: Int32.max).start()
                        }, itemImage: MenuAnimation.menu_mute.value))

                        
                        submenu.addItem(ContextSeparatorItem())
                        submenu.addItem(sound)
                        
                        muteItem.submenu = submenu
                    } else {
                         let submenu = ContextMenu()
                         submenu.addItem(sound)
                         muteItem.submenu = submenu
                     }
                     
                     
                    
                    firstGroup.append(muteItem)
                }
                
                if mainPeer is TelegramUser, !mode.savedMessages {
                    thirdGroup.append(ContextMenuItem(L.chatList.contextClearHistory, handler: {
                        select(.clearHistory)
                        clearHistory(context: context, peer: peer._asPeer(), mainPeer: mainPeer, canDeleteForAll: canDeleteForAll, useLoomCaption: true)
                    }, itemImage: MenuAnimation.menu_clear_history.value))
                    thirdGroup.append(ContextMenuItem(L.chatList.contextDeleteChat, handler: deleteChat, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
                }
                
                if !isSecret {
                    if markAsUnread {
                        firstGroup.append(ContextMenuItem(L.chatList.contextMaskAsUnread, handler: {
                            select(.markUnread)
                            ChatListRowItem.markAsUnread(context: context, peerId: peerId)
                        }, itemImage: MenuAnimation.menu_unread.value))
                        
                    } else if isUnread {
                        firstGroup.append(ContextMenuItem(L.chatList.contextMaskAsRead, handler: {
                            select(.markRead)
                            ChatListRowItem.markAsRead(context: context, peerId: peerId)
                        }, itemImage: MenuAnimation.menu_read.value))
                    }
                }
                
                if isAd {
                    firstGroup.append(ContextMenuItem(L.chatList.contextHidePromo, handler: {
                        AppActions.perform(.chatListHidePromoItem, context, peerId)
                    }, itemImage: MenuAnimation.menu_archive.value))
                }
                if let peer = peer._asPeer() as? TelegramGroup, !isAd, !mode.savedMessages {
                    thirdGroup.append(ContextMenuItem(L.chatList.contextClearHistory, handler: {
                        select(.clearHistory)
                        clearHistory(context: context, peer: peer, mainPeer: mainPeer, canDeleteForAll: canDeleteForAll, useLoomCaption: true)
                    }, itemImage: MenuAnimation.menu_delete.value))
                    thirdGroup.append(ContextMenuItem(L.chatList.contextDeleteAndExit, handler: deleteChat, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
                } else if let peer = peer._asPeer() as? TelegramChannel, !isAd, !peer.flags.contains(.hasGeo), !mode.savedMessages {
                    
                    if case .broadcast = peer.info {
                        thirdGroup.append(ContextMenuItem(L.chatList.contextLeaveChannel, handler: deleteChat, itemMode: .destruct, itemImage: MenuAnimation.menu_leave.value))
                    } else if !isAd {
                        if peer.addressName == nil {
                            thirdGroup.append(ContextMenuItem(L.chatList.contextClearHistory, handler: {
                                select(.clearHistory)
                                clearHistory(context: context, peer: peer, mainPeer: mainPeer, canDeleteForAll: canDeleteForAll, useLoomCaption: true)
                            }, itemImage: MenuAnimation.menu_clear_history.value))
                        } 
                        thirdGroup.append(ContextMenuItem(L.chatList.contextLeaveGroup, handler: deleteChat, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
                    }
                }
                
            } else {
                if !isAd, groupId == .root {
                    firstGroup.append(ContextMenuItem(!isPinned ? L.chatList.contextPin : L.chatList.contextUnpin, handler: togglePin, itemImage: isPinned ? MenuAnimation.menu_unpin.value : MenuAnimation.menu_pin.value))
                }
            }
            
            if mode.savedMessages {
                thirdGroup.append(ContextSeparatorItem())
                thirdGroup.append(ContextMenuItem(L.chatList.contextDelete, handler: deleteChat, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
            }
            
            if groupId != .root, context.layout != .minimisize, let hideStatus = hideStatus, !mode.savedMessages {
                switch hideStatus {
                case .collapsed:
                    firstGroup.append(ContextMenuItem(L.chatList.revealActionExpand, handler: {
                        ChatListRowItem.collapseOrExpandArchive(context: context)
                    }, itemImage: MenuAnimation.menu_expand.value))
                default:
                    firstGroup.append(ContextMenuItem(L.chatList.revealActionCollapse, handler: {
                        ChatListRowItem.collapseOrExpandArchive(context: context)
                    }, itemImage: MenuAnimation.menu_collapse.value))
                }
            }
            
            if peerId != nil {
                firstGroup.append(ContextMenuItem(L.chatList.contextPreview, handler: {
                    previewChat()
                }, itemImage: MenuAnimation.menu_eye.value))
            }
            
            var submenu: [ContextMenuItem] = []
            if case let (peer, folderState)? = folderState {
                for item in filters.list {
                    inner: switch item {
                    case .allChats:
                        break inner;
                    case let .filter(_, _, _, data):
                        
                        let attr = NSMutableAttributedString()
                        attr.append(string: item.title, color: theme.colors.text, font: .normal(.text))
                        InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: item.entities, isPremium: true, playPolicy: item.enableAnimations ? nil : .framesCount(1))

                        let isIncluded = searchPeerFolderContains(item, peer: peer, state: folderState)
                        
                        let menuItem = ChatListFolderMenuItem(item.title, handler: {
                            
                            let limit = context.isPremium ? context.premiumLimits.dialog_filters_chats_limit_premium : context.premiumLimits.dialog_filters_chats_limit_default
                            
                            if !isIncluded {
                                select(.addToFolder)
                            }
                            _ = (folderStateSignal |> mapToSignal { current -> Signal<SearchPeerFolderUpdate, NoError> in
                                guard case let (freshPeer, freshState)? = current else {
                                    return .single(.unchanged)
                                }
                                let result = Atomic<SearchPeerFolderUpdate>(value: .unchanged)
                                return context.engine.peers.updateChatListFiltersInteractively({ list in
                                    var list = list
                                    if let index = list.firstIndex(where: { ChatListUIHooks.shared.chatListFilterId($0) == ChatListUIHooks.shared.chatListFilterId(item) }) {
                                        let update = searchPeerFolderClickUpdate(list[index], peer: freshPeer, state: freshState, isIncluded: isIncluded, limit: limit)
                                        _ = result.swap(update)
                                        if case let .updated(updatedData) = update {
                                            list[index] = list[index].withUpdatedData(updatedData)
                                        }
                                    }
                                    return list
                                }) |> map { _ in result.with { $0 } }
                            } |> deliverOnMainQueue).start(next: { result in
                                switch result {
                                case .includeLimitReached:
                                    if context.isPremium {
                                        alert(for: context.window, info: L.chatList.filterIncludeLimitReached)
                                    } else {
                                        AppActions.perform(.featureShowPremiumLimit, context, (.chatInFolders, nil))
                                    }
                                case .excludeLimitReached:
                                    alert(for: context.window, info: L.chatList.filterExcludeLimitReachedNew(limit))
                                case .folderWouldBeEmpty:
                                    alert(for: context.window, info: L.chatList.filterErrorEmpty)
                                case .updated, .unchanged:
                                    break
                                }
                            })
                           
                        }, state: isIncluded ? .on : nil, itemImage: FolderIcon(item).emoticon.drawable.value, attributedTitle: attr, customTextView: item.entities.isEmpty ? nil : { () -> NSView? in
                            ChatListRowLoomMenu.folderCaption(attr, context: context)
                        })
                        submenu.append(menuItem)
                        menuItem.isEnabled = !isIncluded || !data.categories.isEmpty || data.includePeers.peers.count > 1
                    }
                }
            }
            
            if !submenu.isEmpty {
                let item = ContextMenuItem(L.chatList.filterAddToFolder, itemImage: MenuAnimation.menu_add_to_folder.value)
                let menu = ContextMenu()
                for item in submenu {
                    menu.addItem(item)
                }
                item.submenu = menu
                secondGroup.append(item)
            }

            if let peerId = peerId, peerId.namespace != Namespaces.Peer.SecretChat, !isAd, case .chat = mode, case let .filter(filterId, _, _, _) = filter {
                secondGroup.append(ContextMenuItem(L.chatList.filterRemoveFromFolder, handler: {
                    let limit = context.isPremium ? context.premiumLimits.dialog_filters_chats_limit_premium : context.premiumLimits.dialog_filters_chats_limit_default
                    _ = context.engine.peers.updateChatListFiltersInteractively({ list in
                        var list = list
                        if let index = list.firstIndex(where: { $0.id == filterId }), var data = list[index].data {
                            if data.isShared || data.categories.isEmpty {
                                _ = data.includePeers.removePeer(peerId)
                            } else {
                                if !data.excludePeers.contains(peerId), data.excludePeers.count >= limit {
                                    Queue.mainQueue().async {
                                        alert(for: context.window, info: L.chatList.filterExcludeLimitReachedNew(Int(limit)))
                                    }
                                    return list
                                }
                                _ = data.addExcludePeer(peerId: peerId)
                            }
                            list[index] = list[index].withUpdatedData(data)
                        }
                        return list
                    }).start()
                }, itemImage: MenuAnimation.menu_unarchive.value))
            }
            
            let blocks:[[ContextMenuItem]] = [headGroup, zeroGroup, firstGroup,
                                              secondGroup,
                                              thirdGroup].filter { !$0.isEmpty }
            
            for (i, block) in blocks.enumerated() {
                if i == 0 {
                    items.append(contentsOf: block)
                } else {
                    items.append(ContextSeparatorItem())
                    items.append(contentsOf: block)
                }
            }
            return items
        }
    }
    
    public private(set) var isAutohidden: Bool = false

    public var ctxBadgeNode:BadgeNode? {
        return badgeNode
    }

    private func setupRelativeDateTimer(relativeTo timestamp: TimeInterval) {
        guard let message = messages.first else { return }
        var relativeDateTimestamps: [Int32] = []
        for attribute in message.attributes {
            if let attribute = attribute as? TextEntitiesMessageAttribute {
                for entity in attribute.entities {
                    if case let .FormattedDate(format, timestamp) = entity.type, case .relative = format {
                        relativeDateTimestamps.append(timestamp)
                    }
                }
                break
            }
        }
        relativeDateTimer?.invalidate()
        relativeDateTimer = RelativeDateUpdateTimer(timestamps: relativeDateTimestamps, relativeTo: timestamp, update: { [weak self] in
            self?.updateRelativeDates()
        })
    }

    private func updateRelativeDates() {
        guard let previewCaption else { return }
        let mutable = NSMutableAttributedString(attributedString: previewCaption)
        var replacements: [(NSRange, String, TextViewFormattedDateData)] = []
        mutable.enumerateAttribute(TextInputAttributes.formattedDate, in: NSRange(location: 0, length: mutable.length), options: []) { value, range, _ in
            if let data = value as? TextViewFormattedDateData, data.isRelative {
                let newText = formatDateTimeEntity(format: .relative, date: data.date)
                if newText != data.text {
                    replacements.append((range, newText, data))
                }
            }
        }
        guard !replacements.isEmpty else { return }
        for (range, newText, oldData) in replacements.reversed() {
            var attributes = mutable.attributes(at: range.location, effectiveRange: nil)
            attributes[TextInputAttributes.formattedDate] = TextViewFormattedDateData(text: newText, date: oldData.date, isRelative: true)
            mutable.replaceCharacters(in: range, with: NSAttributedString(string: newText, attributes: attributes))
        }
        self.previewCaption = mutable
    }

    deinit {
        relativeDateTimer?.invalidate()
    }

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
            return 53 + (searchCaptions?.titleHeight ?? measuredTitleHeight ?? 17)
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
        guard let controller = AppActions.perform(.chatListMakeChatControllerWithMode, context, (chatLocation, .preview, holder)) else { return }
        let navigation:NavigationViewController = NavigationViewController(controller, context.window)
        navigation._frameRect = NSMakeRect(0, 0, 400, 500)
        
        let modalController = ChatPreviewModalController(navigation)
        showModal(with: modalController, for: context.window)
        navigation.modal = modalController.modal
    }
    
}

private final class ChatPreviewModalController: ModalController {
    override init(_ controller: NavigationViewController) {
        super.init(controller)
        self.bar = NavigationBarStyle(height: 0)
    }
}
