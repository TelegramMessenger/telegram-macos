import Cocoa
import FoundationUtils
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import FetchManager
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import HiddenChats
import LocalAnimations
import Strings
import AlertsUI
import StarsUI
import StoriesUI
import ChatHistoryModel
import ChatUI
import ChatModeTypes
import InlineStickerLayer
import InputDataUI
import LoomCore
import HTMLBubbles
import AppAnalytics
import TelegramMediaUtils

private final class Arguments {
    let context: any AccountContextProtocol
    let openFilterSettings: (ChatListFilter)->Void
    let createTopic: ()->Void
    let switchOffForum: ()->Void
    let getHideProgress:()->CGFloat?
    let hideDeprecatedSystem:()->Void
    let applySharedFolderUpdates:(ChatFolderUpdates)->Void
    let hideSharedFolderUpdates:()->Void
    let openStory:(StoryInitialIndex?, Bool, Bool)->Void
    let acceptSession:(NewSessionReview)->Void
    let revokeSession:(NewSessionReview)->Void
    init(context: any AccountContextProtocol, openFilterSettings: @escaping(ChatListFilter)->Void, createTopic: @escaping()->Void, switchOffForum: @escaping()->Void, getHideProgress:@escaping()->CGFloat?,  hideDeprecatedSystem:@escaping()->Void, applySharedFolderUpdates:@escaping(ChatFolderUpdates)->Void, hideSharedFolderUpdates: @escaping()->Void, openStory:@escaping(StoryInitialIndex?, Bool, Bool)->Void, acceptSession:@escaping(NewSessionReview)->Void, revokeSession:@escaping(NewSessionReview)->Void) {
        self.context = context
        self.openFilterSettings = openFilterSettings
        self.createTopic = createTopic
        self.switchOffForum = switchOffForum
        self.getHideProgress = getHideProgress
        self.hideDeprecatedSystem = hideDeprecatedSystem
        self.applySharedFolderUpdates = applySharedFolderUpdates
        self.hideSharedFolderUpdates = hideSharedFolderUpdates
        self.openStory = openStory
        self.acceptSession = acceptSession
        self.revokeSession = revokeSession
    }
}

public enum UIChatListEntryId : Hashable {
    case chatId(EngineChatList.Item.Id, PeerId, Int32)
    case groupId(EngineChatList.Group)
    case forum(PeerId)
    case empty
    case loading
    case systemDeprecated
    case sharedFolderUpdated
    case space
    case suspicious
    case birthdays
    case grace
    case custom
    case auction
    case htmlDemo(String)
    case aiAssistant
    case aiChat(Int32)
}


public struct UIChatAdditionalItem : Equatable {
    public static func == (lhs: UIChatAdditionalItem, rhs: UIChatAdditionalItem) -> Bool {
        return lhs.item == rhs.item && lhs.index == rhs.index
    }
    
    public let item: EngineChatList.AdditionalItem
    public let index: Int
}



public struct UIChatListBuyStarsAction : UIChatListTextAction {
    public var text: NSAttributedString
    
    public var info: NSAttributedString
    
    public func action() {
        showStarsTopup(context: context, source: .prolongSubscription(.init(context.myPeer!), 500), for: context.window)
    }
    
    public func dismiss() {
        
    }
    
    public func isEqual(_ rhs: UIChatListTextAction) -> Bool {
        if let _ = rhs as? UIChatListBuyStarsAction {
            return true
        } else {
            return false
        }
    }
    
    private let context: any AccountContextProtocol
    public let canDismiss: Bool
    
    public init(context: any AccountContextProtocol, state: StarsSubscriptionsContext.State) {
        self.context = context
        self.canDismiss = true
        let amount = state.balance
        let peers = state.subscriptions.map(\.peer)
        
        let title: String
        let text: String
        let starsValue = L.chatList.subscriptionsLowBalance(Int(amount.value))
        if let peer = peers.first, peers.count == 1 {
            title = L.chatList.subscriptionsLowBalanceSingleTitle(starsValue, peer._asPeer().compactDisplayTitle)
            text = L.chatList.subscriptionsLowBalanceSingleText
        } else {
            title = L.chatList.subscriptionsLowBalanceMultipleTitle(starsValue)
            text = L.chatList.subscriptionsLowBalanceMultipleText
        }
        let attributedTitle = NSMutableAttributedString(string: "\(clown_space)\(title)", font: .normal(.text), textColor: theme.colors.text)
        attributedTitle.insertEmbedded(.embeddedAnimated(LocalAnimatedSticker.star_currency_new.file), for: clown)
        
        self.text = attributedTitle
        self.info = NSAttributedString(string: text, font: .normal(.text), textColor: theme.colors.grayText)

    }
    
}

public struct UIChatFrozenAction : UIChatListTextAction {
    public var text: NSAttributedString
    
    public var info: NSAttributedString
    
    public func action() {
        LoomScreens.open("passkeys.frozenaccount", context: context, presentation: .modal)
    }
    
    public func dismiss() {
        
    }
    
    public func isEqual(_ rhs: UIChatListTextAction) -> Bool {
        if let _ = rhs as? UIChatFrozenAction {
            return true
        } else {
            return false
        }
    }
    
    private let context: any AccountContextProtocol
    public let canDismiss: Bool
    
    public init(context: any AccountContextProtocol, freezeTime: Int32) {
        self.context = context
        self.canDismiss = false
       
        let attributedTitle = NSMutableAttributedString(string: L.chatList.freezeAccountTitle, font: .medium(.text), textColor: theme.colors.redUI)
        
        self.text = attributedTitle
        let appealLink = context.appConfiguration.getStringValue("freeze_appeal_url", orElse: "https://t.me/spambot")

        let text = L.chatList.freezeAccountTitle
        
        self.info = parseMarkdownIntoAttributedString(text, attributes: .init(body: .init(font: .normal(.text), textColor: theme.colors.grayText), bold: .init(font: .medium(.text), textColor: theme.colors.grayText), link: .init(font: .normal(.text), textColor: theme.colors.accent), linkAttribute: { link in
            return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink(link, { value in
                switch value {
                case "appeal":
                    ChatUIHooks.shared.executeInAppLink(appealLink.nsstring, context, { peerId, _, _, action in
                        confirmLockdownChatNavigation(context: context, peerId: peerId) {
                            if let chatController = AppActions.perform(.chatListMakeChatController, context, (.peer(peerId), action)) {
                                context.bindings.rootNavigation().push(chatController)
                            }
                        }
                    })
                default:
                    LinkHooks.shared.openExternalLink(value, false)
                }
            }))
        }))

    }
    
}


public struct UICustomLinkAction : UIChatListTextAction {
    public var text: NSAttributedString
    
    public var info: NSAttributedString
    
    public func action() {
        let context = self.context
        ChatUIHooks.shared.executeInAppLink(self.url.nsstring, context, { peerId, _, messageId, action in
            confirmLockdownChatNavigation(context: context, peerId: peerId) {
                if let controller = AppActions.perform(.chatListMakeChatAdditionControllerWithFocus, context, (.peer(peerId), .init(messageId: messageId), action)) {
                    context.bindings.rootNavigation().push(controller)
                }
            }
        })
    }
    
    public func dismiss() {
        _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: self.id).start()
    }
    
    public func isEqual(_ rhs: UIChatListTextAction) -> Bool {
        if let _ = rhs as? UICustomLinkAction {
            return true
        } else {
            return false
        }
    }
    
    private let context: any AccountContextProtocol
    private let id: String
    private let url: String
    public var canDismiss: Bool {
        return true
    }
    
    public init(context: any AccountContextProtocol, id: String, url: String, title: ServerSuggestionInfo.Item.Text, subtitle: ServerSuggestionInfo.Item.Text) {
        self.context = context
        self.id = id
        self.url = url
               
        let text = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: title.entities)], for: title.string, message: nil, context: context, fontSize: .text, openInfo: { peerId, _, messageId, initAction in
            
        }, textColor: theme.colors.text, isDark: theme.colors.isDark, bubbled: false).mutableCopy() as! NSMutableAttributedString
        
        InlineStickerItem.apply(to: text, associatedMedia: [:], entities: title.entities, isPremium: true)
        
        self.text = text
        
        let info = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: subtitle.entities)], for: subtitle.string, message: nil, context: context, fontSize: .text, openInfo: { _, _ ,_ , _ in }, textColor: theme.colors.grayText, isDark: theme.colors.isDark, bubbled: false).mutableCopy() as! NSMutableAttributedString
        
        InlineStickerItem.apply(to: info, associatedMedia: [:], entities: subtitle.entities, isPremium: true)

        
        self.info = info

    }
    
}




public struct UIHiddenChatsAddAction : UIChatListTextAction {
    private let account: Account

    public init(account: Account) {
        self.account = account
    }

    public var text: NSAttributedString {
        return .initialize(string: L.hiddenChats.widgetAddChats, color: theme.colors.accent, font: .medium(.text))
    }

    public var info: NSAttributedString {
        return .initialize(string: L.hiddenChats.addChatsInfo, color: theme.colors.grayText, font: .normal(.text))
    }

    public func action() {
        HiddenChatsEntry.shared.addChats?(self.account)
    }

    public func dismiss() {
        HiddenChatsContext.context(for: self.account).dismissAddHint()
    }

    public var canDismiss: Bool {
        return true
    }

    public var icon: CGImage? {
        return nil
    }

    public func isEqual(_ rhs: any UIChatListTextAction) -> Bool {
        return rhs is UIHiddenChatsAddAction
    }
}

public protocol UIChatListTextAction {
    var text: NSAttributedString { get }
    var info: NSAttributedString { get }
    
    func action() -> Void
    func dismiss() -> Void
    
    var canDismiss: Bool { get }
    
    var icon: CGImage? { get }
    
    func isEqual(_ rhs: any UIChatListTextAction) -> Bool
}

public extension UIChatListTextAction {
    var icon: CGImage? {
        return nil
    }
}

struct UICrashReportAction : UIChatListTextAction {
    let card: ChatListCrashReportCard
    let text: NSAttributedString
    let info: NSAttributedString

    init(card: ChatListCrashReportCard) {
        self.card = card
        self.text = .initialize(string: card.title, color: theme.colors.text, font: .medium(.text))
        self.info = .initialize(string: card.info, color: theme.colors.grayText, font: .normal(.text))
    }

    var icon: CGImage? {
        return card.icon
    }

    var canDismiss: Bool {
        return true
    }

    func action() {
        card.action()
    }

    func dismiss() {
        card.dismiss()
    }

    func isEqual(_ rhs: any UIChatListTextAction) -> Bool {
        if let rhs = rhs as? UICrashReportAction {
            return rhs.card.id == card.id && rhs.card.title == card.title && rhs.card.info == card.info
        } else {
            return false
        }
    }
}

 

public enum UIChatListEntry : Identifiable, Comparable {
    
    public struct ChatListAuctionInfo : Equatable {
        public var active: [GiftAuctionContext.State]
    }
    
    case chat(EngineChatList.Item, [PeerListState.InputActivities.Activity], UIChatAdditionalItem?, filter: ChatListFilter, generalStatus: ItemHideStatus?, selectedForum: PeerId?, appearMode: PeerListState.AppearMode, hideContent: Bool, folders: FilterData?, communityCategories: [PeerId: ChatListFilterPeerCategories], canPreviewChat: Bool, assistantReply: Bool)
    case group(Int, EngineChatList.GroupItem, Bool, ItemHideStatus, PeerListState.AppearMode, Bool, EngineStorySubscriptions?)
    case empty(ChatListFilter, PeerListMode, SplitViewState, PeerEquatable?, hideContent: Bool)
    case systemDeprecated(ChatListFilter)
    case auction(ChatListAuctionInfo)
    case sharedFolderUpdated(ChatFolderUpdates)
    case suspicious(NewSessionReview)
    case birthdays([UIChatListBirthday])
    case custom(any UIChatListTextAction)
    case grace(Bool)
    case space
    case loading(ChatListFilter)
    case htmlDemo(Int, String)
    case aiAssistant(ChatListAIAssistantItem)
    case aiChat(ChatListAIChatItem, appearMode: PeerListState.AppearMode, hideContent: Bool)
    public static func == (lhs: UIChatListEntry, rhs: UIChatListEntry) -> Bool {
        switch lhs {
        case let .chat(entry, activity, additionItem, filter, generalStatus, selectedForum, appearMode, hideContent, folders, communityCategories, canPreviewChat, assistantReply):
            if case .chat(entry, activity, additionItem, filter, generalStatus, selectedForum, appearMode, hideContent, folders, communityCategories, canPreviewChat, assistantReply) = rhs {
               return true
            } else {
                return false
            }
        case let .group(index, item, animated, isHidden, appearMode, hideContent, storyState):
            if case .group(index, item, animated, isHidden, appearMode, hideContent, storyState) = rhs {
                return true
            } else {
                return false
            }
        case let .empty(filter, mode, state, peer, hideContent):
            if case .empty(filter, mode, state, peer, hideContent) = rhs {
                return true
            } else {
                return false
            }
        case let .systemDeprecated(filter):
            if case .systemDeprecated(filter) = rhs {
                return true
            } else {
                return false
            }
        case let .birthdays(birthdays):
            if case .birthdays(birthdays) = rhs {
                return true
            } else {
                return false
            }
        case let .grace(canClose):
            if case .grace(canClose) = rhs {
                return true
            } else {
                return false
            }
        case .space:
            if case .space = rhs {
                return true
            } else {
                return false
            }
        case let .sharedFolderUpdated(updates):
            if case .sharedFolderUpdated(updates) = rhs {
                return true
            } else {
                return false
            }
        case let .suspicious(session):
            if case .suspicious(session) = rhs {
                return true
            } else {
                return false
            }
        case let .custom(lhsAction):
            if case let .custom(rhsAction) = rhs {
                return lhsAction.isEqual(rhsAction)
            } else {
                return false
            }
        case let .loading(filter):
            if case .loading(filter) = rhs {
                return true
            } else {
                return false
            }
        case let .auction(info):
            if case .auction(info) = rhs {
                return true
            } else {
                return false
            }
        case let .aiAssistant(item):
            if case .aiAssistant(item) = rhs {
                return true
            } else {
                return false
            }
        case let .aiChat(item, appearMode, hideContent):
            if case .aiChat(item, appearMode, hideContent) = rhs {
                return true
            } else {
                return false
            }
        case let .htmlDemo(index, id):
            if case .htmlDemo(index, id) = rhs {
                return true
            } else {
                return false
            }
        }
    }

    public var index: ChatListIndex {
        switch self {
        case let .chat(entry, _, additionItem, _, _, _, _, _, _, _, _, _):
            if let additionItem = additionItem {
                var current = MessageIndex.absoluteUpperBound().globalPredecessor()
                for _ in 0 ..< additionItem.index {
                    current = current.globalPredecessor()
                }
                return ChatListIndex(pinningIndex: 0, messageIndex: current)
            }
            switch entry.index {
            case let .chatList(index):
                return index
            case let .forum(pinnedIndex, timestamp, threadId, namespace, id):
                let index: UInt16?
                
                if threadId == 1, entry.threadData?.isHidden == true {
                    index = 0
                } else {
                    switch pinnedIndex {
                    case .none:
                        index = nil
                    case let .index(value):
                        index = UInt16(value + 1)
                    }
                }
                
                return ChatListIndex(pinningIndex: index, messageIndex: .init(id: MessageId(peerId: entry.renderedPeer.peerId, namespace: namespace, id: id), timestamp: timestamp))
            }
        case .space:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound())
        case let .group(id, _, _, _, _, _, _):
            var index = MessageIndex.absoluteUpperBound().globalPredecessor().globalPredecessor()
            for _ in 0 ..< id {
                index = index.peerLocalPredecessor()
            }
            return ChatListIndex(pinningIndex: 0, messageIndex: index)
        case .empty:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalPredecessor().globalPredecessor())
        case .systemDeprecated:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalPredecessor().globalPredecessor())
        case .suspicious:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalPredecessor().globalPredecessor())
        case .sharedFolderUpdated:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalPredecessor().globalPredecessor())
        case .birthdays:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalSuccessor())
        case .custom:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalSuccessor())
        case .grace:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalSuccessor())
        case .loading:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalPredecessor())
        case .auction:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalPredecessor())
        case .aiAssistant:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalPredecessor())
        case let .aiChat(item, _, _):
            return UIChatListEntry.aiChatIndex(item)
        case let .htmlDemo(index, _):
            var messageIndex = MessageIndex.absoluteUpperBound().globalPredecessor().globalPredecessor().globalPredecessor()
            for _ in 0 ..< index {
                messageIndex = messageIndex.globalPredecessor()
            }
            return ChatListIndex(pinningIndex: 0, messageIndex: messageIndex)
        }
    }

    public static func < (lhs: UIChatListEntry, rhs: UIChatListEntry) -> Bool {
       return lhs.index < rhs.index
    }
    
    public var stableId: UIChatListEntryId {
        switch self {
        case let .chat(entry, _, _, filterId, _, _, _, _, _, _, _, _):
            if entry.renderedPeer.peer.map({ TelegramUtilsHooks.shared.peerIsForum($0._asPeer()) }) == true, entry.threadData == nil {
                return .forum(entry.renderedPeer.peerId)
            } else {
                return .chatId(entry.id, entry.renderedPeer.peerId, ChatListUIHooks.shared.chatListFilterId(filterId))
            }
        case let .group(_, group, _, _, _, _, _):
            return .groupId(group.id)
        case .empty:
            return .empty
        case .systemDeprecated:
            return .systemDeprecated
        case .sharedFolderUpdated:
            return .sharedFolderUpdated
        case .loading:
            return .loading
        case .suspicious:
            return .suspicious
        case .birthdays:
            return .birthdays
        case .custom:
            return .custom
        case .auction:
            return .auction
        case .grace:
            return .grace
        case .space:
            return .space
        case let .htmlDemo(_, id):
            return .htmlDemo(id)
        case .aiAssistant:
            return .aiAssistant
        case let .aiChat(item, _, _):
            return .aiChat(item.id)
        }
    }

    static func aiChatIndex(_ item: ChatListAIChatItem) -> ChatListIndex {
        return ChatListAgentsFolder.index(peerId: item.peer.id, id: item.id, timestamp: item.timestamp, pinned: item.pinned)
    }

}



fileprivate func makeChatListEntryItem(_ entry: AppearanceWrapperEntry<UIChatListEntry>, arguments: Arguments, initialSize: NSSize, groupId: EngineChatList.Group, listMode: PeerListMode) -> ChatListRow {
    switch entry.entry {
    case let .chat(item, activities, addition, filter, hideStatus, selectedForum, appearMode, hideContent, filterData, communityCategories, previewChat, assistantReply):
        var pinnedType: ChatListPinnedType = .some
        if let addition = addition {
            pinnedType = .ad(addition.item)
        } else if entry.entry.index.pinningIndex == nil {
            pinnedType = .none
        }
        let messages = item.messages.map {
            $0._asMessage()
        }
        let mode: ChatListRowItem.Mode
        if listMode.isSavedMessages {
            mode = .savedMessages(item.renderedPeer.peerId.toInt64())
        } else {
            if let data = item.threadData, case let .forum(id) = item.id {
                mode = .topic(id, data)
            } else {
                mode = .chat
            }
        }
        
        return ChatListRowItem(initialSize, context: arguments.context, stableId: entry.entry.stableId, mode: mode, messages: messages, index: entry.entry.index, readState: item.readCounters, draft: item.draft, pinnedType: pinnedType, renderedPeer: item.renderedPeer, forumTopicData: item.forumTopicData, forumTopicItems: item.topForumTopicItems, activities: activities, associatedGroupId: groupId, isMuted: item.isMuted, hasFailed: item.hasFailed, hasUnreadMentions: item.hasUnseenMentions, hasUnreadReactions: item.hasUnseenReactions, hasUnreadVotes: item.hasUnseenPollVotes, hasAssistantReply: assistantReply, filter: filter, hideStatus: hideStatus, appearMode: appearMode, hideContent: hideContent, getHideProgress: arguments.getHideProgress, selectedForum: selectedForum, autoremoveTimeout: item.autoremoveTimeout, story: item.storyStats, openStory: arguments.openStory, isContact: item.isContact, displayAsTopics: item.displayAsTopicList, folders: filterData, communityCategories: communityCategories, canPreviewChat: previewChat)

    case let .group(_, item, animated, hideStatus, appearMode, hideContent, storyState):
        var messages:[Message] = []
        if let message = item.topMessage {
            messages.append(message._asMessage())
        }
        return ChatListRowItem(initialSize, context: arguments.context, stableId: entry.entry.stableId, pinnedType: .none, groupId: item.id, groupItems: item.items, messages: messages, unreadCount: item.unreadCount, animateGroup: animated, hideStatus: hideStatus, appearMode: appearMode, hideContent: hideContent, getHideProgress: arguments.getHideProgress, openStory: arguments.openStory, storyState: storyState)
    case let .empty(filter, mode, state, peer, hideContent):
        return ChatListEmptyRowItem(initialSize, stableId: entry.stableId, filter: filter, mode: mode, peer: peer?.peer, layoutState: state, hideContent: hideContent, context: arguments.context, openFilterSettings: arguments.openFilterSettings, createTopic: arguments.createTopic, switchOffForum: arguments.switchOffForum)
    case .systemDeprecated:
        return ChatListSystemDeprecatedItem(initialSize, stableId: entry.stableId, hideAction: arguments.hideDeprecatedSystem)
    case let .sharedFolderUpdated(updates):
        return ChatListFolderUpdatedRowItem(initialSize, stableId: entry.stableId, updates: updates, action: {
            arguments.applySharedFolderUpdates(updates)
        }, hide: arguments.hideSharedFolderUpdates)
    case let .suspicious(session):
        return SuspiciousAuthRowItem(initialSize, stableId: entry.stableId, context: arguments.context, session: session, accept: arguments.acceptSession, revoke: arguments.revokeSession)
    case let .birthdays(birthdays):
        if birthdays.isEmpty {
            return ChatListAddBirthdayItem(initialSize, stableId: entry.stableId, context: arguments.context)
        } else {
            return ChatListBirthdayItem(initialSize, stableId: entry.stableId, birthdays: birthdays, context: arguments.context)
        }
    case let .grace(canClose):
        return ChatListGraceRowItem(initialSize, stableId: entry.stableId, context: arguments.context, canClose: canClose)
    case let .loading(filter):
        return ChatListLoadingRowItem(initialSize, stableId: entry.stableId, filter: filter, context: arguments.context)
    case .space:
        return ChatListRow(initialSize, stableId: entry.stableId)
    case let .custom(action):
        if let suggestion = action as? UICustomLinkAction {
            return ChatListTextActionRowItem(initialSize, stableId: entry.stableId, context: arguments.context, suggestion: suggestion)
        }
        return ChatListTextActionRowItem(initialSize, stableId: entry.stableId, context: arguments.context, title: action.text, info: action.info, icon: action.icon, canDismiss: action.canDismiss, action: action.action, dismiss: action.dismiss)
    case let .auction(info):
        return ChatListAuctionInfoItem(initialSize, stableId: entry.stableId, context: arguments.context, info: info)
    case let .aiAssistant(item):
        return AIAssistantChatListRowItem(initialSize, context: arguments.context, stableId: entry.stableId, item: item)
    case let .aiChat(item, appearMode, hideContent):
        return AIChatListRowItem(initialSize, context: arguments.context, stableId: entry.stableId, item: item, appearMode: appearMode, hideContent: hideContent)
    case let .htmlDemo(_, id):
        return HTMLDemoChatListRowItem(initialSize, context: arguments.context, stableId: entry.stableId, chat: HTMLDemoCatalog.chat(id)!)
    }
}

struct ChatListStateProjection: Equatable {
    struct Filter: Equatable {
        let filter: ChatListFilter
        let tabs: [ChatListFilter]
        let showTags: Bool
        let requestTimestamp: TimeInterval
    }
    let activities: PeerListState.InputActivities
    let appear: PeerListState.AppearMode
    let controllerAppear: PeerListState.AppearMode
    let forumPeer: PeerListState.ForumData?
    let hiddenItems: PeerListHiddenItems
    let mode: PeerListMode
    let selectedForum: PeerId?
    let splitState: SplitViewState
    let filterData: Filter

    init(_ state: PeerListState) {
        self.activities = PeerListState.InputActivities(activities: state.activities.activities.filter { space, _ in
            if case .voiceChat = space.category {
                return false
            }
            return true
        })
        self.appear = state.appear
        self.controllerAppear = state.controllerAppear
        self.forumPeer = state.forumPeer
        self.hiddenItems = state.hiddenItems
        self.mode = state.mode
        self.selectedForum = state.selectedForum
        self.splitState = state.splitState
        self.filterData = Filter(filter: state.filterData.filter, tabs: state.filterData.tabs, showTags: state.filterData.showTags, requestTimestamp: state.filterData.requestTimestamp)
    }
}

public struct FilterData : Equatable {
    public let filter: ChatListFilter
    public let tabs: [ChatListFilter]
    public let sidebar: Bool
    public let showTags: Bool
    public let request: ChatListIndexRequest
    public let badges: ChatListFilterBadges
    public let requestTimestamp: TimeInterval
    public var isTop: Bool
    public init(filter: ChatListFilter = .allChats, tabs: [ChatListFilter] = [], sidebar: Bool = false, showTags: Bool = false, request: ChatListIndexRequest = .Initial(50, nil), badges: ChatListFilterBadges = .init(total: 0, filters: []), requestTimestamp: TimeInterval = CACurrentMediaTime(), isTop: Bool = true) {
        self.filter = filter
        self.tabs = tabs
        self.sidebar = sidebar
        self.request = request
        self.badges = badges
        self.showTags = showTags
        self.requestTimestamp = requestTimestamp
        self.isTop = isTop
    }
    
    public var isEmpty: Bool {
        return self.tabs.isEmpty || (self.tabs.count == 1 && self.tabs[0] == .allChats)
    }
    
    public var isFirst: Bool {
        return self.tabs.firstIndex(of: filter) == 0
    }
    public func withUpdatedFilterId(_ filterId: Int32?) -> FilterData {
        let filter = self.tabs.first(where: { ChatListUIHooks.shared.chatListFilterId($0) == filterId }) ?? .allChats
        return FilterData(filter: filter, tabs: self.tabs, sidebar: self.sidebar, showTags: self.showTags, request: self.request, badges: self.badges, requestTimestamp: self.requestTimestamp, isTop: self.isTop)
    }
    public func withUpdatedFilter(_ filter: ChatListFilter?) -> FilterData {
        let filter = filter ?? self.tabs.first ?? .allChats
        return FilterData(filter: filter, tabs: self.tabs, sidebar: self.sidebar, showTags: self.showTags, request: self.request, badges: self.badges, requestTimestamp: self.requestTimestamp, isTop: self.isTop)
    }
    public func withUpdatedTabs(_ tabs:  [ChatListFilter]) -> FilterData {
        return FilterData(filter: self.filter, tabs: tabs, sidebar: self.sidebar, showTags: self.showTags, request: self.request, badges: self.badges, requestTimestamp: self.requestTimestamp, isTop: self.isTop)
    }
    public func withUpdatedSidebar(_ sidebar: Bool) -> FilterData {
        return FilterData(filter: self.filter, tabs: self.tabs, sidebar: sidebar, showTags: self.showTags, request: self.request, badges: self.badges, requestTimestamp: self.requestTimestamp, isTop: self.isTop)
    }
    public func withUpdatedShowTags(_ showTags: Bool) -> FilterData {
        return FilterData(filter: self.filter, tabs: self.tabs, sidebar: self.sidebar, showTags: showTags, request: self.request, badges: self.badges, requestTimestamp: self.requestTimestamp, isTop: self.isTop)
    }
    public func withUpdatedRequest(_ request: ChatListIndexRequest, removeAnimation: Bool) -> FilterData {
        return FilterData(filter: self.filter, tabs: self.tabs, sidebar: sidebar, showTags: self.showTags, request: request, badges: self.badges, requestTimestamp: removeAnimation ? CACurrentMediaTime() : self.requestTimestamp, isTop: self.isTop)
    }
    public func withUpdatedIsTop(_ isTop: Bool) -> FilterData {
        return FilterData(filter: self.filter, tabs: self.tabs, sidebar: sidebar, showTags: self.showTags, request: request, badges: badges, requestTimestamp: self.requestTimestamp, isTop: isTop)
    }
    public func withUpdatedBadges(_ badges: ChatListFilterBadges) -> FilterData {
        return FilterData(filter: self.filter, tabs: self.tabs, sidebar: sidebar, showTags: self.showTags, request: request, badges: badges, requestTimestamp: self.requestTimestamp, isTop: self.isTop)
    }
    
}


public class ChatListController<Context: AccountContextProtocol> : PeersListController<Context>, ChatListControllerKind {
    
    private let folderUpdatesDisposable = MetaDisposable()

    public override func selectFilter(_ filter: ChatListFilter) {
        updateFilter { $0.withUpdatedFilter(filter) }
    }

    public func updateFilter(_ f:(FilterData)->FilterData) {

        let previousData = stateValue.with { $0.filterData }
        let data = f(previousData)
        let selectsAnotherFolder = ChatListUIHooks.shared.chatListFilterId(previousData.filter) != ChatListUIHooks.shared.chatListFilterId(data.filter)

        if !ChatListAgentsFolder.isAgents(data.filter), chatListFolderSelectionIsLocked(data, selectsAnotherFolder: selectsAnotherFolder, isPremium: context.isPremium, freeLimit: context.premiumLimits.dialog_filters_limit_default) {
            AppActions.perform(.featureShowPremiumLimit, context, (.folders, nil))
            return
        }
        
        var changedFolder = false
        
        updateState { previous in
            var previous = previous
            var current = f(previous.filterData)
            if ChatListUIHooks.shared.chatListFilterId(previous.filterData.filter) != ChatListUIHooks.shared.chatListFilterId(current.filter) {
                current = current.withUpdatedRequest(.Initial(max(Int(context.window.frame.height / 70) + 3, 12), nil), removeAnimation: false).withUpdatedIsTop(true)
                changedFolder = true
            }
            previous.filterData = current
            return previous
        }
        
        if changedFolder {
            self.removeRevealStateIfNeeded(nil)
            loomRows?.scrollToTop()
            if ChatListAgentsFolder.isAgents(data.filter) {
                self.folderUpdatesDisposable.set(nil)
            } else {
                self.folderUpdatesDisposable.set(context.engine.peers.pollChatFolderUpdates(folderId: ChatListUIHooks.shared.chatListFilterId(data.filter)).start())
            }
            self.genericView.searchView.change(state: .None,  true)
        }

        setCenterTitle(self.defaultBarTitle)
    }
    
    private let previousChatList:Atomic<EngineChatList?> = Atomic(value: nil)
    private let loomPreparedList: Atomic<EngineChatList?> = Atomic(value: nil)
    private let loomShownList: Atomic<EngineChatList?> = Atomic(value: nil)
    private let first = Atomic(value:true)
    private let animated = Atomic(value: false)
    private let downloadsDisposable = MetaDisposable()
    private let removalUndoDisposable = MetaDisposable()
    private let disposable = MetaDisposable()
    private let reorderDisposable = MetaDisposable()
    private let globalPeerDisposable = MetaDisposable()
    private let animateGroupNextTransition:Atomic<EngineChatList.Group?> = Atomic(value: nil)
    
    private let downloadsSummary: DownloadsSummary
    
    private let suggestAutoarchiveDisposable = MetaDisposable()
    
    private var didSuggestAutoarchive: Bool = false
    
    private var preloadStorySubscriptionsDisposable: Disposable?
    private var preloadStoryResourceDisposables: [MediaId: Disposable] = [:]
    private var lockdownMediaObserver: NSObjectProtocol?

    private let subContext: StarsSubscriptionsContext?

    
    private let filterDisposable = MetaDisposable()
    private(set) var loomRows: ChatListLoomBody?
    private var makeLoomItem: ((AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow)?
    private lazy var messageCounterContext: Int = ObjectIdentifier(self).hashValue
    private var visibleMessageCountersScheduled = false
    

    
    public override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
    }
    
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        #if DEBUG
        NotificationCenter.default.post(name: Notification.Name("LaunchTimeline.mark"), object: "chatList.viewDidLoad")
        #endif
        
        let initialSize = self.atomicSize
        let context = self.context
        let previousChatList = self.previousChatList
        let loomPreparedList = self.loomPreparedList
        let first = Atomic<(hasEarlier: Bool, hasLater: Bool)>(value: (hasEarlier: false, hasLater: false))
        let scrollUp:Atomic<Bool> = self.first
        let groupId = self.mode.groupId
        let mode = self.mode
        let animated: Atomic<Bool> = self.animated
        let animateGroupNextTransition = self.animateGroupNextTransition
        var scroll:TableScrollState? = nil
        var appliedLoomTopRequest: ChatListIndexRequest?
        
        let preferHighQualityStories: Signal<Bool, NoError> = combineLatest(
            context.sharedContext.baseApplicationSettings
            |> map { settings in
                return settings.highQualityStories
            }
            |> distinctUntilChanged,
            context.engine.data.subscribe(
                TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)
            )
        )
        |> map { setting, peer -> Bool in
            let isPremium = peer?.isPremium ?? false
            return setting && isPremium
        }
        |> distinctUntilChanged

        
        lockdownMediaObserver = NotificationCenter.default.addObserver(forName: LockdownContentPolicy.lockdownChanged, object: nil, queue: .main) { [weak self] _ in
            if let self, LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) {
                for disposable in self.preloadStoryResourceDisposables.values {
                    disposable.dispose()
                }
                self.preloadStoryResourceDisposables.removeAll()
            }
        }
        self.preloadStorySubscriptionsDisposable = (self.context.engine.messages.preloadStorySubscriptions(isHidden: self.mode.groupId == .archive, preferHighQuality: preferHighQualityStories)
                   |> deliverOnMainQueue).start(next: { [weak self] resources in
                       guard let `self` = self else {
                           return
                       }
                       guard !LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) else { return }
                       
                       var validIds: [MediaId] = []
                       for (_, info) in resources.sorted(by: { $0.value.priority < $1.value.priority }) {
                           if let mediaId = info.media.id {
                               validIds.append(mediaId)
                               if self.preloadStoryResourceDisposables[mediaId] == nil {
                                   self.preloadStoryResourceDisposables[mediaId] = preloadStoryMedia(context: self.context, info: info).startStrict()
                               }
                           }
                       }
                       
                       var removeIds: [MediaId] = []
                       for (id, disposable) in self.preloadStoryResourceDisposables {
                           if !validIds.contains(id) {
                               removeIds.append(id)
                               disposable.dispose()
                           }
                       }
                       for id in removeIds {
                           self.preloadStoryResourceDisposables.removeValue(forKey: id)
                       }
                   })



        let arguments = Arguments(context: context, openFilterSettings: { filter in
            if case .filter = filter, !ChatListAgentsFolder.isAgents(filter) {
                if let controller = AppActions.perform(.chatListMakeFilterController, context, filter) ?? nil {
                    context.bindings.rootNavigation().push(controller)
                }
            } else if let controller = AppActions.perform(.chatListMakeFiltersListController, context, ()) {
                context.bindings.rootNavigation().push(controller)
            }
        }, createTopic: {
            switch mode {
            case let .forum(peerId, _, _):
                ForumUI.createTopic(peerId, context: context)
            default:
                break
            }
        }, switchOffForum: {
            switch mode {
            case let .forum(peerId, _, _):
                _ = context.engine.peers.setChannelForumMode(id: peerId, isForum: false, displayForumAsTabs: true).start()
            default:
                break
            }
        }, getHideProgress: { [weak self] in
            return self?.getSwipeProgress()
        }, hideDeprecatedSystem: {
            _ = updateInAppNotificationSettingsInteractively(accountManager: context.sharedContext.accountManager, {
                $0.withUpdatedDeprecatedNotice(Int32(Date().timeIntervalSince1970 + 31 * 24 * 60 * 60))
            }).start()
        }, applySharedFolderUpdates: { [weak self] updates in
            if let filter = self?.filterValue.filter {
                if let controller = AppActions.perform(.chatListMakeSharedFolderClosureController, context, .joinChats(updates: updates, content: updates.chatFolderLinkContents, filter: filter)) ?? nil {
                    showModal(with: controller, for: context.window)
                }
            }
        }, hideSharedFolderUpdates: { [weak self] in
            if let filter = self?.filterValue.filter {
                _ = context.engine.peers.hideChatFolderUpdates(folderId: ChatListUIHooks.shared.chatListFilterId(filter)).start()
            }
        }, openStory: { initialId, singlePeer, isHidden in
            ChatUIHooks.shared.showStories(context, isHidden, initialId, singlePeer)
        }, acceptSession: { session in
            showModalText(for: context.window, text: L.newSessionReview.acceptText, title: L.newSessionReview.acceptTitle, callback: { _ in
                LoomScreens.open("settings.sessions", context: context, presentation: .push)
            })
            _ = context.engine.privacy.confirmNewSessionReview(id: session.id).start()
        }, revokeSession: { session in
            _ = context.engine.privacy.terminateAnotherSession(id: session.id).start()
            LoomScreens.open("passkeys.suspiciousrevoke", context: context, state: ["location": .string(session.location), "device": .string(session.device)], presentation: .modal)
        })

        let loomRows = ChatListLoomBody(context: context, groupId: groupId, savedMessages: mode.isSavedMessages)
        let makeLoomItem: (AppearanceWrapperEntry<UIChatListEntry>) -> ChatListRow = { entry in
            makeChatListEntryItem(entry, arguments: arguments, initialSize: initialSize.with { $0 }, groupId: groupId, listMode: mode)
        }
        self.loomRows = loomRows
        self.makeLoomItem = makeLoomItem
        if let loomRows {
            loomRows.makeItem = makeLoomItem
            genericView.listOverlay = loomRows.view
            loomRows.screen.loomView?.allowsRevealDirection = { [weak self] direction in
                guard let self, self.context.layout != .minimisize else { return false }
                return direction < 0 || self.mode.isPlain && self.mode.groupId != .archive && !self.mode.isForum
            }
            genericView.forwardLoomListScroll = { [weak loomRows] event in
                guard let view = loomRows?.screen.loomView, let scroll = view.firstScroll() else { return false }
                view.scrollWheel(with: event, scrolling: scroll)
                return true
            }
            loomRows.onOpen = { [weak self] key in
                self?.openLoomRow(key)
            }
            moveListSelection = { [weak self] direction, wraps in
                self?.moveLoomSelection(direction, wraps: wraps) ?? false
            }
            loomRows.onMenu = { [weak self] key, event in
                self?.showLoomRowMenu(key, event: event)
            }
            loomRows.onReorder = { [weak self, weak loomRows] moved, reference, down in
                guard let self, let loomRows else {
                    return
                }
                if case let .forum(peerId, _, _) = self.mode {
                    let threadIds = loomRows.pinnedKeys.compactMap { key -> Int64? in
                        guard let entry = loomRows.pinnedEntry(for: key),
                              case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = entry,
                              item.threadData != nil, case let .forum(id) = item.id else { return nil }
                        return id
                    }
                    _ = self.first.swap(true)
                    self.reorderDisposable.set(self.context.engine.peers.setForumChannelPinnedTopics(id: peerId, threadIds: threadIds).start())
                    return
                }
                guard let movedEntry = loomRows.pinnedEntry(for: moved) else { return }
                let movedId = PinnedItemId.peer(movedEntry.index.messageIndex.id.peerId)
                let referenceId = reference.flatMap { loomRows.pinnedEntry(for: $0) }.map { PinnedItemId.peer($0.index.messageIndex.id.peerId) }
                self.reorderPinned(movedId, reference: referenceId, down: down)
            }
            loomRows.onAutohide = { [weak self] autohide, hidden in
                self?.updateHiddenItemsState { current in
                    var current = current
                    if autohide.archive {
                        current.archive = .hidden(hidden)
                    } else {
                        current.generalTopic = .hidden(hidden)
                    }
                    return current
                }
            }
            loomRows.onDrop = { [weak self] key, files, pasteboard in
                self?.dropOnLoomRow(key, files: files, pasteboard: pasteboard)
            }
            loomRows.onScrollEvent = { [weak self] event in
                return self?.processScroll(event) ?? false
            }
            loomRows.onScrolled = { [weak self] in
                self?.processScroll()
            }
            loomRows.onScrolledAway = { [weak self] away in
                self?.genericView.scrolledAway = away
            }
            loomRows.onLiveScrollEnd = { [weak self] in
                self?.storyRevealDidEndLiveScroll()
            }
            loomRows.onViewportChange = { [weak self] in
                self?.scheduleVisibleMessageCounters()
            }
            genericView.onListVisibilityChange = { [weak self] in
                self?.scheduleVisibleMessageCounters()
            }
            genericView.onListInsets = { [weak loomRows] top, bottom, animated in
                loomRows?.setSpace(height: top, animated: animated)
                loomRows?.setBottomInset(bottom)
            }
            self.storyRevealBody = loomRows
            genericView.updateScrollerInset(animated: false)
        }
        
        let previousLocation: Atomic<ChatLocation?> = Atomic(value: nil)
        globalPeerDisposable.set((context.globalPeerHandler.get() |> deliverOnMainQueue).start(next: { [weak self] location in
            if previousLocation.swap(location) != location {
                self?.removeRevealStateIfNeeded(nil)
            }
            
            self?.removeHighlightEvents()
            
            self?.updateHighlightEvents(location != nil)
            
            if location == nil {
                self?.setHighlightEvents()
            }
        }))

        
        let hiddenChats = HiddenChatsContext.context(for: context.account)
        let chatHistoryView: Signal<(ChatListViewUpdate, FilterData, Bool, ChatFolderUpdates?), NoError> = combineLatest(filterSignal |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs.filter == rhs.filter && lhs.request == rhs.request
        }), hiddenChats.visibility) |> mapToSignal { data, visibility in
            
            let baseFilter: ChatListFilter? = ChatListAgentsFolder.isAgents(data.filter) ? .allChats : data.filter
            let filtersHiddenChats: Bool
            switch mode.location {
            case .chatList, .savedMessagesChats:
                filtersHiddenChats = true
            default:
                filtersHiddenChats = false
            }
            let archiveState: Signal<HiddenChatsArchiveState, NoError> = filtersHiddenChats && mode.groupId == .root ? hiddenChats.archivedHiddenState(visibility) : .single(.unaffected)
            let updates: Signal<ChatFolderUpdates?, NoError>
            if case let .filter(folderId, _, _, folder) = data.filter, folder.isShared {
                updates = (.single(nil) |> then(context.engine.peers.subscribedChatFolderUpdates(folderId: folderId))) |> distinctUntilChanged
            } else {
                updates = .single(nil)
            }
            let signal = combineLatest(archiveState, updates, chatListViewForLocation(chatListLocation: mode.location, location: data.request, filter: filtersHiddenChats ? visibility.apply(to: baseFilter) : baseFilter, account: context.account))
            return  signal |> map { archiveState, updates, view in
                var view = view
                if filtersHiddenChats {
                    view.list = visibility.apply(to: view.list, archive: archiveState)
                }
                return (view, data, false, updates)
            }
        }
        
        //            self.storyList =

        
        let storyState: Signal<EngineStorySubscriptions?, NoError>
        if self.mode.groupId == .root {
            storyState = combineLatest(context.engine.messages.storySubscriptions(isHidden: true), HiddenChatsContext.context(for: context.account).visibility) |> map { stories, visibility in
                return Optional(visibility.apply(to: stories))
            }
        } else {
            storyState = .single(nil)
        }
        
        let suspiciousSession: Signal<[NewSessionReview], NoError> = newSessionReviews(postbox: context.account.postbox)

        let previousLayout: Atomic<SplitViewState> = Atomic(value: context.layout)
                
        
        let aiChats: Signal<[ChatListAIChatItem], NoError>
        if case .plain = self.mode {
            aiChats = AppActions.perform(.chatListAIChats, context, ()) ?? .single([])
        } else {
            aiChats = .single([])
        }
        let suggestions = combineLatest(context.engine.notices.getServerProvidedSuggestions(), AppActions.perform(.chatListCrashReportCard, context, ()) ?? .single(nil), AppActions.perform(.chatListAIAssistant, context, ()) ?? .single(nil), aiChats)
        let birthdays: Signal<[UIChatListBirthday], NoError> = combineLatest(context.engine.notices.getServerDismissedSuggestions(), context.account.stateManager.contactBirthdays, HiddenChatsContext.context(for: context.account).visibility) |> map { dismissed, list, visibility in
            return (list.filter {
                $0.value.isToday && visibility.isVisible($0.key)
            }, dismissed)
        } |> mapToSignal { values, dismissed in
            return context.account.postbox.transaction { transaction in
                var birthdays:[UIChatListBirthday] = []
                if !dismissed.contains(ServerProvidedSuggestion.todayBirthdays.id) {
                    for (key, value) in values {
                        if let peer = transaction.getPeer(key) {
                            birthdays.append(.init(birthday: value, peer: .init(peer)))
                        }
                    }
                }
                return birthdays
            }
        }
        
        let myBirthday = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Birthday(id: context.peerId))
        
        let subState: Signal<StarsSubscriptionsContext.State?, NoError>
        if let subContext {
            subState = subContext.state |> map(Optional.init)
        } else {
            subState = .single(nil)
        }
        
        
        let appConfiguration = context.account.postbox.preferencesView(keys: [PreferencesKeys.appConfiguration]) |> map { view in
            return view.values[PreferencesKeys.appConfiguration]?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue
        }
        
        
        
        let loomPreparation = loomRows?.preparation
        let list: Signal<Void, NoError> = combineLatest(queue: prepareQueue, chatHistoryView, appearanceSignal, stateUpdater |> map(ChatListStateProjection.init) |> distinctUntilChanged, appNotificationSettings(accountManager: context.sharedContext.accountManager), additionalSettings(accountManager: context.sharedContext.accountManager), storyState, suspiciousSession, suggestions, birthdays, myBirthday, subState, appConfiguration, context.giftAuctionsManager.state, PendingChatRemovals.get(context).hiddenPeerIds) |> mapToQueue { [weak loomPreparation] value, appearance, state, inAppSettings, additionalSettings, storyState, suspiciousSession, suggestionsAndCrashReport, birthdays, myBirthday, missingBalanceState, appConfiguration, activeAuctions, pendingRemovals -> Signal<Void, NoError> in
            let (suggestions, crashReportCard, aiAssistant, aiChats) = suggestionsAndCrashReport
                                
            let filterData = value.1
            guard filterData.filter == state.filterData.filter else { return .complete() }
            let rowFolders = FilterData(filter: .allChats, tabs: state.filterData.tabs.filter { !ChatListAgentsFolder.isAgents($0) }, sidebar: false, showTags: state.filterData.showTags, request: .Initial(50, nil), badges: .init(total: 0, filters: []), requestTimestamp: 0, isTop: true)
            let folderUpdates = value.3
            let update = value.0
            let removeNextAnimation = update.removeNextAnimation
            let previous = first.swap((hasEarlier: update.list.hasEarlier,
                                       hasLater: update.list.hasLater))
            
            let ignoreFlags = scrollUp.swap(false)
            
            if !ignoreFlags || (!ignoreFlags && (previous.hasEarlier != update.list.hasEarlier || previous.hasLater != update.list.hasLater) && !removeNextAnimation) {
                scroll = nil
            }
            

            _ = previousChatList.swap(update.list)
            let showsOnlyAgents = ChatListAgentsFolder.isAgents(filterData.filter)
            var prepare:[(EngineChatList.Item, UIChatAdditionalItem?)] = []
            for value in update.list.items where !showsOnlyAgents {
                prepare.append((value, nil))
            }
            
            let hiddenItems: PeerListHiddenItems = state.hiddenItems
            
            if !update.list.hasLater, case .allChats = filterData.filter {
                let items = update.list.additionalItems.filter {
                    !hiddenItems.promo.contains($0.item.renderedPeer.peerId)
                }
                for (i, current) in items.enumerated() {
                    prepare.append((current.item, UIChatAdditionalItem(item: current, index: i + update.list.groupItems.count)))
                }
            }
            if !pendingRemovals.isEmpty, !state.mode.isSavedMessages {
                prepare.removeAll(where: { item in
                    if case let .chatList(peerId) = item.0.id {
                        return pendingRemovals.contains(peerId)
                    }
                    return false
                })
            }
            var mapped: [UIChatListEntry] = prepare.map { item in
                let space: PeerActivitySpace
                var generalStatus: ItemHideStatus? = nil
                switch item.0.id {
                case let .forum(threadId):
                    space = .init(peerId: item.0.renderedPeer.peerId, category: .thread(threadId))
                    if threadId == 1, item.0.threadData?.isHidden == true {
                        generalStatus = state.hiddenItems.generalTopic ?? .hidden(true)
                    }
                case let .chatList(peerId):
                    space = .init(peerId: peerId, category: .global)
                }
                return .chat(item.0, state.activities.activities[space] ?? [], item.1, filter: filterData.filter, generalStatus: generalStatus, selectedForum: state.selectedForum, appearMode: state.controllerAppear, hideContent: state.appear == .short, folders: rowFolders, communityCategories: update.communityCategories, canPreviewChat: additionalSettings.previewChats, assistantReply: aiAssistant?.unreadPeers.contains(item.0.renderedPeer.peerId) ?? false)
            }
            
            if case .filter = filterData.filter, mapped.isEmpty || showsOnlyAgents {} else {
                if !update.list.hasLater, state.appear != .short {
                    let hideStatus: ItemHideStatus = hiddenItems.archive
                    for (i, group) in update.list.groupItems.reversed().enumerated() {
                        mapped.append(.group(i, group, animateGroupNextTransition.swap(nil) == group.id, hideStatus, state.controllerAppear, state.appear == .short, storyState))
                    }
                    if state.mode == .plain, state.filterData.filter == .allChats, !update.list.hasLater {
                        if update.list.groupItems.isEmpty, let storyState = storyState, !storyState.items.isEmpty {
                            mapped.append(.group(0, .init(id: .archive, topMessage: nil, items: [], unreadCount: 0), animateGroupNextTransition.swap(nil) == .archive, hideStatus, state.controllerAppear, state.appear == .short, storyState))
                        }
                    }
                }
            }
            if let aiAssistant, aiAssistant.showsRow, state.mode == .plain, state.forumPeer == nil, state.filterData.filter == .allChats {
                mapped.append(.aiAssistant(aiAssistant))
            }
            if !aiChats.isEmpty, state.mode == .plain, state.forumPeer == nil, ChatListAgentsFolder.showsAgents(in: state.filterData.filter) {
                var lowerBound: ChatListIndex?
                var upperBound: ChatListIndex?
                var inWindow = true
                if update.list.hasEarlier || update.list.hasLater {
                    let indices: [ChatListIndex] = update.list.items.compactMap { item in
                        if case let .chatList(index) = item.index {
                            return index
                        }
                        return nil
                    }
                    if indices.isEmpty {
                        inWindow = false
                    } else {
                        lowerBound = update.list.hasEarlier ? indices.min() : nil
                        upperBound = update.list.hasLater ? indices.max() : nil
                    }
                }
                if inWindow {
                    for item in aiChats {
                        let index = UIChatListEntry.aiChatIndex(item)
                        if let lowerBound, index < lowerBound {
                            continue
                        }
                        if let upperBound, upperBound < index {
                            continue
                        }
                        mapped.append(.aiChat(item, appearMode: state.controllerAppear, hideContent: state.appear == .short))
                    }
                }
            }
            if state.mode == .plain, state.forumPeer == nil, appConfiguration.getGeneralValue("dev", orElse: 0) == 1 {
                for (index, chat) in HTMLDemoCatalog.chats.enumerated() {
                    mapped.append(.htmlDemo(index, chat.id))
                }
            }
            
           
            
            if mapped.isEmpty {
                if !update.list.isLoading {
                    mapped.append(.empty(filterData.filter, mode, state.splitState, .init(state.forumPeer?.peer), hideContent: state.appear == .short))
                } else {
                    mapped.append(.loading(filterData.filter))
                }
            } else {
                if update.list.isLoading, !showsOnlyAgents {
                    mapped.append(.loading(filterData.filter))
                }
            }
            
            
            var additionItems: [UIChatListEntry] = []
            
            
            if let suspiciousSession = suspiciousSession.first, mode == .plain, state.splitState != .minimisize, state.forumPeer == nil {
                additionItems.append(.suspicious(suspiciousSession))
            }
            if let crashReportCard, state.mode == .plain, state.splitState != .minimisize, state.filterData.filter == .allChats, state.forumPeer == nil {
                additionItems.append(.custom(UICrashReportAction(card: crashReportCard)))
            }
            if state.mode == .plain, !update.list.hasLater, state.splitState != .minimisize, state.filterData.filter == .allChats, state.forumPeer == nil {
                if suggestions.contains(where: { $0 == .starsSubscriptionLowBalance }), let missingBalanceState {
                    if missingBalanceState.balance.value > 0, !missingBalanceState.subscriptions.isEmpty {
                        additionItems.append(.custom(UIChatListBuyStarsAction(context: context, state: missingBalanceState)))
                    }
                }
            }
            
            if state.mode == .plain, !update.list.hasLater, state.splitState != .minimisize, state.filterData.filter == .allChats, state.forumPeer == nil {
                for suggestion in suggestions {
                    switch suggestion {
                    case let .link(id, url, title, subtitle):
                        additionItems.append(.custom(UICustomLinkAction(context: context, id: id, url: url, title: title, subtitle: subtitle)))
                    default:
                        break
                    }
                }
            }
            
            if state.mode == .plain, !update.list.hasLater, state.splitState != .minimisize, state.filterData.filter == .allChats, state.forumPeer == nil {
                if suggestions.contains(.gracePremium) {
                    additionItems.append(.grace(true))
                }
            }
                        
            if state.mode == .plain, !update.list.hasLater, state.splitState != .minimisize, state.filterData.filter == .allChats, state.forumPeer == nil {
                if suggestions.contains(.setupBirthday), myBirthday == nil {
                    additionItems.append(.birthdays([]))
                } else {
                    if !birthdays.isEmpty {
                        additionItems.append(.birthdays(birthdays))
                    }
                }
            }
            
            let freezeTime = appConfiguration.getGeneralValue("freeze_since_date", orElse: 0)
            
            if freezeTime != 0, state.forumPeer == nil {
                additionItems.append(.custom(UIChatFrozenAction(context: context, freezeTime: freezeTime)))
            }

            
            
            if FastSettings.systemUnsupported(inAppSettings.deprecatedNotice), mode == .plain, state.splitState == .single, state.forumPeer == nil {
                additionItems.append(.systemDeprecated(filterData.filter))
            }
            if let updates = folderUpdates, state.forumPeer == nil {
                additionItems.append(.sharedFolderUpdated(updates))
            }
            
            var auction: UIChatListEntry.ChatListAuctionInfo? = nil
            
            let activeAuctions = activeAuctions.filter { $0.myState.bidAmount != nil }
            
            if !activeAuctions.isEmpty {
                auction = .init(active: activeAuctions)
            }
            
            if let auction {
                additionItems.insert(.auction(auction), at: 0)
            }
            
            let hiddenChatsVisibility = HiddenChatsContext.context(for: context.account).current
            if mode.groupId == .root, case .chatList = mode.location, hiddenChatsVisibility.isPrivate {
                additionItems = hiddenChatsVisibility.addHintDismissed ? [] : [.custom(UIHiddenChatsAddAction(account: context.account))]
                mapped.removeAll(where: { entry in
                    if case .empty = entry {
                        return true
                    }
                    return false
                })
            }
            
            if let first = additionItems.first {
                mapped.append(first)
            }
            
            
            var animated = animated.swap(true)
                        
            if value.2 {
                animated = false
                scroll = .up(true)
            }
            
            if state.filterData.requestTimestamp + 2 > CACurrentMediaTime() {
                animated = false
            }
            
            
            let layoutUpdated = previousLayout.swap(context.layout) != context.layout
                        
            if layoutUpdated {
                scroll = .up(false)
                animated = false
            }
            
            mapped.append(.space)

            let entries = mapped.sorted().map { entry -> AppearanceWrapperEntry<UIChatListEntry> in
                return AppearanceWrapperEntry(entry: entry, appearance: appearance)
            }
            
            
            guard let loomPreparation else { return .complete() }
            let scrollToTop: Bool?
            if case let .up(animate)? = scroll {
                scrollToTop = animate
            } else if case let .up(animate)? = update.scroll,
                      !update.list.hasLater, !update.list.isLoading,
                      appliedLoomTopRequest != filterData.request {
                appliedLoomTopRequest = filterData.request
                scrollToTop = animate
            } else {
                scrollToTop = nil
            }
            if update.scroll == nil { appliedLoomTopRequest = nil }
            let folderId = ChatListUIHooks.shared.chatListFilterId(filterData.filter)
            loomPreparation.prepare(entries.reversed(), width: initialSize.with { $0 }.width, folderId: folderId, animated: animated, scrollToTop: scrollToTop, makeItem: makeLoomItem)
            _ = loomPreparedList.swap(update.list)
            return .single(Void())
        }
        
        
        
        disposable.set((list |> deliverOnMainQueue).start(next: { [weak self] in
            self?.applyPreparedRows()
        }))
      
        
        
        let requestMoreIn: (ScrollDirection, EngineChatList?) -> Void = { [weak self] direction, view in
            self?.removeRevealStateIfNeeded(nil)

            if let strongSelf = self, let view = view {
                var messageIndex:EngineChatList.Item.Index?
                
                let isTop: Bool
                
                switch direction {
                case .bottom:
                    if view.hasEarlier {
                        messageIndex = view.items.first?.index
                        isTop = false
                    } else {
                        isTop = true
                    }
                case .top:
                    if view.hasLater {
                        messageIndex = view.items.last?.index
                        isTop = false
                    } else {
                        isTop = true
                    }
                case .none:
                    isTop = true
                }
                if let messageIndex = messageIndex {
                    _ = animated.swap(false)
                    if let timestamp = strongSelf.state?.filterData.requestTimestamp {
                        if timestamp + 0.5 > CACurrentMediaTime() {
                            return
                        }
                    }
                    strongSelf.updateFilter {
                        $0.withUpdatedRequest(.Index(messageIndex, nil), removeAnimation: true).withUpdatedIsTop(isTop)
                    }
                } else {
                    strongSelf.updateFilter {
                        $0.withUpdatedIsTop(isTop)
                    }
                }
            }
            
        }
        loomRows?.loadBlockedUntil = { [weak self] in
            self?.state.map { $0.filterData.requestTimestamp + 0.5 }
        }
        loomRows?.onLoadMore = { [weak self] direction in
            requestMoreIn(direction, self?.loomShownList.with { $0 } ?? previousChatList.with { $0 })
        }
        
        let filterView = chatListFilterPreferences(engine: context.engine) |> deliverOnMainQueue |> distinctUntilChanged
        let filterBadges = chatListFilterItems(engine: context.engine, accountManager: context.sharedContext.accountManager) |> deliverOnMainQueue |> distinctUntilChanged
        
        switch mode {
        case let .filter(filterId):
            filterDisposable.set(combineLatest(filterView, filterBadges).start(next: { [weak self] filters, badges in
                var shouldBack: Bool = false
                self?.updateFilter { current in
                    var current = current
                    if let updated = filters.list.first(where: { ChatListUIHooks.shared.chatListFilterId($0) == filterId }) {
                        current = current.withUpdatedFilter(updated)
                    } else {
                        shouldBack = true
                        current = current.withUpdatedFilter(nil)
                    }
                    current = current.withUpdatedBadges(badges)
                    current = current.withUpdatedTabs([])
                    return current
                }
                if shouldBack {
                    self?.navigationController?.back()
                }
            }))
        case .folder:
            filterDisposable.set(filterView.start(next: { [weak self] filters in
                self?.updateFilter( { current in
                    var current = current
                    current = current.withUpdatedTabs(filters.list)
                        .withUpdatedSidebar(filters.sidebar)
                        .withUpdatedShowTags(filters.showTags)
                    return current
                } )
            }))
        default:
            var first: Bool = true
            let hasAgents: Signal<Bool, NoError>
            if case .plain = mode {
                hasAgents = (.single(false) |> then((AppActions.perform(.chatListAIChats, context, ()) ?? .single([])) |> map { !$0.isEmpty })) |> distinctUntilChanged |> deliverOnMainQueue
            } else {
                hasAgents = .single(false)
            }
            filterDisposable.set(combineLatest(filterView, filterBadges, hasAgents).start(next: { [weak self] filters, badges, hasAgents in
                let tabs = ChatListAgentsFolder.tabs(filters.list, hasAgents: hasAgents && !filters.sidebar)
                self?.updateFilter( { current in
                    var current = current
                    current = current.withUpdatedTabs(tabs)
                        .withUpdatedSidebar(filters.sidebar)
                        .withUpdatedShowTags(filters.showTags)
                    if !first, let updated = tabs.first(where: { ChatListUIHooks.shared.chatListFilterId($0) == ChatListUIHooks.shared.chatListFilterId(current.filter) }) {
                        current = current.withUpdatedFilter(updated)
                    } else {
                        current = current.withUpdatedFilter(nil)
                    }
                    current = current.withUpdatedBadges(badges)
                    return current
                } )
                first = false
            }))
        }
        
        switch mode {
        case .folder, .plain, .filter:
            let downloadArguments: DownloadsControlArguments = DownloadsControlArguments(open: { [weak self] in
                self?.makeDownloadSearch()
            }, navigate: { [weak self] messageId in
                self?.open(with: .chatId(.chatList(messageId.peerId), messageId.peerId, -1), messageId: messageId, initialAction: nil, close: false, forceAnimated: true)
            })
            
            downloadsDisposable.set(self.downloadsSummary.state.start(next: { [weak self] state in
                self?.genericView.updateDownloads(state, context: context, arguments: downloadArguments, animated: true)
            }))

            let pendingRemovals = PendingChatRemovals.get(context)
            removalUndoDisposable.set((pendingRemovals.toast |> deliverOnMainQueue).start(next: { [weak self, pendingRemovals] toast in
                self?.genericView.updateRemovalUndo(toast, context: context, undo: { [weak pendingRemovals] in
                    pendingRemovals?.undo()
                }, animated: true)
            }))
        default:
            break
        }
        
    }
    
    public func collapseOrExpandArchive() {
        updateHiddenItemsState { current in
            var current = current
            switch current.archive {
            case .collapsed:
                current.archive = .normal
            default:
                current.archive = .collapsed
            }
            return current
        }
    }
    
    public func hidePromoItem(_ peerId: PeerId) {
        updateHiddenItemsState { current in
            var current = current
            var promo = current.promo
            promo.insert(peerId)
            current.promo = promo
            return current
        }
        _ = hideAccountPromoInfoChat(account: self.context.account, peerId: peerId).start()
    }
    
    public func toggleHideArchive() {
        updateHiddenItemsState { current in
            var current = current
            switch current.archive {
            case .hidden:
                current.archive = .normal
            default:
                current.archive = .hidden(true)
            }
            return current
        }
    }
    
    
    public func setAnimateGroupNextTransition(_ groupId: EngineChatList.Group) {
        _ = self.animateGroupNextTransition.swap(groupId)
        
    }
    
    
    private var listAtTop: Bool {
        return loomRows?.isAtTop ?? true
    }

    public override func listContains(_ id: UIChatListEntryId) -> Bool {
        return loomRows?.has(id) ?? false
    }

    public override func listChangeSelection(_ id: UIChatListEntryId?) {
        loomRows?.selectNavigationEntry(id)
    }

    private func openLoomRow(_ key: String) {
        guard let loomRows, let makeLoomItem, let item = loomRows.item(for: key, makeItem: makeLoomItem) else {
            return
        }
        guard selectionWillChange(row: -1, item: item, byClick: true) else {
            return
        }
        let isNew = loomRows.selectedKey != key
        if item is ChatListRowItem || item is ChatListAuctionInfoItem {
            loomRows.select(key)
        }
        selectionDidChange(row: -1, item: item, byClick: true, isNew: isNew)
    }

    private func moveLoomSelection(_ direction: Int, wraps: Bool) -> Bool {
        guard let loomRows, let makeLoomItem else {
            return false
        }
        let rows = loomRows.order.filter { loomRows.isChatRow($0) }
        let selection = ChatListKeyboardSelection.move(
            rows: rows, selected: loomRows.selectedKey, direction: direction, wraps: wraps,
            in: loomRows.screen.loomView, topInset: genericView.navigationHeight
        ) { key -> (item: ChatListRow, isNew: Bool)? in
            guard let item = loomRows.item(for: key, makeItem: makeLoomItem), selectionWillChange(row: -1, item: item, byClick: false) else {
                return nil
            }
            let isNew = loomRows.selectedKey != key
            loomRows.select(key)
            return (item, isNew)
        }
        if let selection {
            selectionDidChange(row: -1, item: selection.item, byClick: false, isNew: selection.isNew)
        }
        return true
    }

    private let loomMenuDisposable = MetaDisposable()

    private func dropOnLoomRow(_ key: String, files: [String], pasteboard: NSPasteboard.Name) {
        guard let loomRows, let makeLoomItem, let item = loomRows.item(for: key, makeItem: makeLoomItem) as? ChatListRowItem else {
            return
        }
        guard let peer = item.peer, peer.canSendMessage(false, threadData: item.mode.threadData), let chatLocation = item.chatLocation else {
            return
        }
        let context = self.context
        let board = NSPasteboard(name: pasteboard)
        if let tiff = board.data(forType: .tiff) {
            _ = (putToTemp(imageData: tiff) |> deliverOnMainQueue).start(next: { path in
                ChatUIHooks.shared.navigateToChatWithFocus(context.bindings.rootNavigation(), context, chatLocation, nil, .files(list: [path], behavior: .automatic))
            })
        } else {
            let list = files.filter { path in
                if let size = fileSize(path) {
                    return AppActions.perform(.featureFileSizeLimitExceed, context, size) ?? true
                }
                return false
            }
            if !list.isEmpty {
                ChatUIHooks.shared.navigateToChatWithFocus(context.bindings.rootNavigation(), context, chatLocation, nil, .files(list: list, behavior: .automatic))
            }
        }
    }

    private func showLoomRowMenu(_ key: String, event: NSEvent?) {
        guard let loomRows, let makeLoomItem, let item = loomRows.item(for: key, makeItem: makeLoomItem), let event = event ?? NSApp.currentEvent else {
            return
        }
        let menus = (item as? ChatListBirthdayItem).map { Signal<[ContextMenuItem], NoError>.single($0.loomMenuItems()) } ?? item.menuItems(in: .zero)
        loomMenuDisposable.set((menus |> deliverOnMainQueue |> take(1)).start(next: { [weak self, weak loomRows] items in
            guard let self, let loomRows, let loomView = loomRows.screen.loomView else { return }
            var options = LoomMenuOptions(event: event, anchor: loomView.popoverAnchor(id: key))
            options.style = LoomMenuDocument.style(.current(presentation.colors))
            ChatListRowLoomMenu.configureMedia(in: &options, for: items, context: self.context)
            options.onShow = { [weak loomRows] in loomRows?.setContextMenuRow(key, visible: true) }
            options.onClose = { [weak loomRows] in loomRows?.setContextMenuRow(key, visible: false) }
            loomRows.rowMenu.present(items, in: loomView, options: options) { records in
                _ = loomRows.screen.handle("rowMenuItems", [records])
            }
        }))
    }

    private func applyPreparedRows() {
        guard let loomRows else {
            self.readyOnce()
            return
        }
        _ = loomShownList.swap(loomPreparedList.with { $0 })
        loomRows.flush()
        self.readyOnce()
        let needPreload = previousChatList.with { $0?.hasLater == false }
        var preloadItems: Set<ChatHistoryPreloadItem> = Set()
        if needPreload {
            switch mode {
            case .plain, .folder:
                preloadItems = Set(loomRows.preload)
            default:
                break
            }
        }
        if self.isOnScreen {
            context.account.viewTracker.chatListPreloadItems.set(.single(preloadItems) |> delay(0.2, queue: prepareQueue))
        }
    }

    private func scheduleVisibleMessageCounters() {
        guard !visibleMessageCountersScheduled else {
            return
        }
        visibleMessageCountersScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else {
                return
            }
            self.visibleMessageCountersScheduled = false
            self.updateVisibleMessageCounters()
        }
    }

    private func updateVisibleMessageCounters() {
        var threads: [(peerId: PeerId, threadId: Int64?)] = []
        let entries: [UIChatListEntry] = mode.isSavedMessages ? [] : (loomRows?.visibleEntries() ?? [])
        for entry in entries {
            guard case let .chat(item, _, nil, _, _, _, _, _, _, _, _, _) = entry else {
                continue
            }
            if case let .chatList(peerId) = item.id {
                if peerId.namespace != Namespaces.Peer.SecretChat {
                    threads.append((peerId: peerId, threadId: nil))
                }
            } else if case let .forum(threadId) = item.id, case let .forum(peerId, _, _) = mode {
                threads.append((peerId: peerId, threadId: threadId))
            }
        }
        context.account.viewTracker.updateVisibleMessageCounters(context: messageCounterContext, threads: threads)
    }

    public override func updateSwipingState(_ state: SwipeState, controller: ViewController, isPrevious: Bool) {
        super.updateSwipingState(state, controller: controller, isPrevious: isPrevious)
        guard isPrevious, controller.stake.keepLeft > 0, let loomRows else {
            return
        }
        switch state {
        case .start, .swiping:
            loomRows.setHideProgress(getSwipeProgress() ?? 0, settle: false)
        case .success:
            loomRows.setHideProgress(1, settle: true)
        case .failed:
            loomRows.setHideProgress(0, settle: true)
        }
    }

    private func reorderPinned(_ itemId: PinnedItemId, reference referenceId: PinnedItemId?, down: Bool) {
        let groupId: EngineChatList.Group = self.mode.groupId
        let location: TogglePeerChatPinnedLocation
        switch self.filterValue.filter {
        case .allChats:
            location = .group(groupId._asGroup())
        case let .filter(id, _, _, _):
            location = .filter(id)
        }
        let engine = context.engine
        let signal = engine.peers.getPinnedItemIds(location: location) |> mapToSignal { itemIds -> Signal<Bool, NoError> in
            guard itemIds.contains(itemId) else {
                return .single(false)
            }
            var itemIds = itemIds.filter { $0 != itemId }
            if let referenceId, let index = itemIds.firstIndex(of: referenceId) {
                itemIds.insert(itemId, at: down ? index + 1 : index)
            } else if down {
                itemIds.append(itemId)
            } else {
                itemIds.insert(itemId, at: 0)
            }
            return engine.peers.reorderPinnedItemIds(location: location, itemIds: itemIds)
        }
        _ = first.swap(true)
        reorderDisposable.set(signal.start())
    }
    
    
    public override func scrollup(force: Bool = false) {
        
        if force {
            self.loomRows?.scrollToTop()
            return
        }
        
        if searchSection != nil {
            updateState { current in
                var current = current
                current.peerTag = nil
                current.hashtag = nil
                current.selectedTag = .chats
                current.searchState = .None
                return current
            }
            self.genericView.searchView.change(state: .None, true)
            return
        }
        
        let view = self.previousChatList.with { $0 }
        
        if self.listAtTop, view?.hasLater == false {
            switch mode {
            case .folder:
                navigationController?.back()
                return
            case .filter:
                navigationController?.back()
                return
            case .plain:
                break
            case .forum:
                navigationController?.back()
                return
            case .savedMessagesChats:
                return
            case .community:
                break
            }
        }
        
        
        let scrollToTop:()->Void = { [weak self] in
            guard let `self` = self else {return}

            let view = self.previousChatList.modify({$0})
            if view?.hasLater == true {
                _ = self.first.swap(true)
                self.updateFilter {
                    $0.withUpdatedRequest(.Initial(50, .up(true)), removeAnimation: true).withUpdatedIsTop(true)
                }
            } else {
                if self.listAtTop {
                    if !self.revealStoriesState(), self.filterValue.filter != .allChats {
                        self.updateFilter {
                            $0.withUpdatedFilter(nil)
                        }
                    }
                } else {
                    self.loomRows?.scrollToTop()
                }
                self.updateFilter {
                    $0.withUpdatedIsTop(true)
                }
            }
        }
        scrollToTop()
    }
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        context.account.viewTracker.updateMessageCounterContextShown(context: messageCounterContext, isShown: true)
        scheduleVisibleMessageCounters()
        
        subContext?.load(force: true)
        
        let isLocked = ChatListUIHooks.shared.appPasslock() ?? .single(false)
        
        
        
        
        self.suggestAutoarchiveDisposable.set(combineLatest(queue: .mainQueue(), isLocked, context.isKeyWindow, context.engine.notices.getServerProvidedSuggestions()).start(next: { [weak self] locked, isKeyWindow, values in
                guard let strongSelf = self, let navigation = strongSelf.navigationController else {
                    return
                }
                if strongSelf.didSuggestAutoarchive {
                    return
                }
                if !values.contains(.autoarchivePopular) {
                    return
                }
                if !isKeyWindow {
                    return
                }
                if navigation.stackCount > 1 {
                    return
                }
                if locked {
                    return
                }
                strongSelf.didSuggestAutoarchive = true
                
                let context = strongSelf.context
                _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.autoarchivePopular.id).startStandalone()
                
                verifyAlert_button(for: context.window, header: L.alert.hideNewChatsHeader, information: L.alert.hideNewChatsText, ok: L.alert.hideNewChatsOK, cancel: L.alert.hideNewChatsCancel, successHandler: { _ in
                    AppActions.perform(.chatListOpenPrivacySettings, context, ())
                })
                
            }))
    

        if loomRows != nil {
            context.window.set(mouseHandler: { [weak self] event in
                self?.handleLoomRevealWheel(event) == true ? .invoked : .rejected
            }, with: self, for: .scrollWheel, priority: .high)
        }

        
      
        
        if context.bindings.rootNavigation().stackCount == 1 {
            setHighlightEvents()
        }
    }

    private func handleLoomRevealWheel(_ event: NSEvent) -> Bool {
        guard let loomView = loomRows?.screen.loomView else { return false }
        var point: CGPoint?
        if event.phase == .began || event.phase == .mayBegin, let content = loomView.window?.contentView {
            let location = event.locationInWindow
            let parentPoint = content.superview?.convert(location, from: nil) ?? location
            if let hit = content.hitTest(parentPoint), hit === loomView || hit.isDescendant(of: loomView) {
                point = loomView.convert(location, from: nil)
            }
        }
        return loomView.handleRevealScrollWheel(event, at: point)
    }
    
    private func setHighlightEvents() {
        
        removeHighlightEvents()

        if let loomRows, let makeLoomItem {
            let canHighlight: (String) -> Bool = { [weak self, weak loomRows] key in
                guard let self, let loomRows, let item = loomRows.item(for: key, makeItem: makeLoomItem) else { return false }
                return self.selectionWillChange(row: -1, item: item, byClick: false)
            }
            context.window.set(handler: { [weak loomRows] _ -> KeyHandlerResult in
                loomRows?.moveHighlight(-1, canHighlight: canHighlight)
                return .invoked
            }, with: self, for: .UpArrow, priority: .low)
            context.window.set(handler: { [weak loomRows] _ -> KeyHandlerResult in
                loomRows?.moveHighlight(1, canHighlight: canHighlight)
                return .invoked
            }, with: self, for: .DownArrow, priority: .low)
        }
    }
    
    private func removeHighlightEvents() {
        loomRows?.highlight(nil)
        context.window.remove(object: self, for: .DownArrow, forceCheckFlags: true)
        context.window.remove(object: self, for: .UpArrow, forceCheckFlags: true)
    }
    
    private func removeRevealStateIfNeeded(_ ignoreId: PeerId?, includingTracking: Bool = false) {
        if let loomRows {
            if includingTracking {
                loomRows.screen.loomView?.closeReveal()
            } else {
                loomRows.closeIdleReveal()
            }
        }
    }
    
    private func _openChat(_ index: Int) {
        if let loomRows {
            let keys = loomRows.order
            guard !keys.isEmpty else {
                return
            }
            var index = index
            if loomRows.isChatRow(keys[0]) {
                if loomRows.isHiddenRow(keys[0]) {
                    index += 1
                }
            } else {
                index += 1
                if keys.count > 1, loomRows.isChatRow(keys[1]), loomRows.isHiddenRow(keys[1]) {
                    index += 1
                }
            }
            if keys.count > index {
                let key = keys[index]
                if !loomRows.consumeShortcutForReveal(on: key) {
                    openLoomRow(key)
                }
            }
        }
    }
    
    public func openChat(_ index: Int, force: Bool = false) {
        if case .forum = self.mode {
            _openChat(index)
        } else if case .folder = self.mode {
            _openChat(index)
        } else if force  {
            _openChat(index)
        } else {
            let prefs = chatListFilterPreferences(engine: context.engine) |> deliverOnMainQueue |> take(1)
            
            _ = prefs.start(next: { [weak self] filters in
                if filters.isEmpty {
                    self?._openChat(index)
                } else if filters.list.count > index {
                    if self?.filterValue.filter != filters.list[index] {
                        Analytics.shared.send(AnalyticsEvents.chatListFolderSelect(folderKind: filters.list[index] == .allChats ? .allChats : .custom, via: .shortcut))
                    }
                    self?.updateFilter {
                        $0.withUpdatedFilter(filters.list[index])
                    }
                    self?.scrollup(force: true)
                } else {
                    self?._openChat(index)
                }
            })
        }
    }
    
    public override var removeAfterDisapper: Bool {
        return false
    }
    

    
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        context.window.removeAllHandlers(for: self)
        
        removeRevealStateIfNeeded(nil, includingTracking: true)
        
        suggestAutoarchiveDisposable.set(nil)
    }
    
    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        context.account.viewTracker.updateMessageCounterContextShown(context: messageCounterContext, isShown: false)
    }
    
//    override func getLeftBarViewOnce() -> BarView {
//        return MajorBackNavigationBar(self, context: context, excludePeerId: context.peerId)
//    }
    
    
    deinit {
        context.account.viewTracker.endMessageCounterContext(context: messageCounterContext)
        disposable.dispose()
        reorderDisposable.dispose()
        globalPeerDisposable.dispose()
        filterDisposable.dispose()
        suggestAutoarchiveDisposable.dispose()
        downloadsDisposable.dispose()
        removalUndoDisposable.dispose()
        folderUpdatesDisposable.dispose()
        preloadStorySubscriptionsDisposable?.dispose()
        if let lockdownMediaObserver {
            NotificationCenter.default.removeObserver(lockdownMediaObserver)
        }
        for (_, disposable) in preloadStoryResourceDisposables {
            disposable.dispose()
        }
    }
    
    
    public override var enableBack: Bool {
        switch mode {
        case .folder, .filter:
            return true
        default:
            return false
        }
    }
    
    public override var defaultBarTitle: String {
        switch mode {
        case .filter:
            return filterValue.filter.title
        default:
            return localizedString("Telegram.ChatListController")
        }
    }

    public override func returnKeyAction() -> KeyHandlerResult {
        if let loomRows, let key = loomRows.highlightedKey {
            openLoomRow(key)
            return .invoked
        }
        return super.returnKeyAction()
    }

    public override func escapeKeyAction() -> KeyHandlerResult {
        if mode.groupId == .archive, let navigation = navigationController {
            navigation.back()
            return .invoked
        }
        if case .forum = mode, let navigation = navigationController {
            navigation.back()
            return .invoked
        }
        if case .savedMessagesChats = mode, let navigation = navigationController {
            navigation.back()
            return .invoked
        }
        if !self.filterValue.isFirst {
            Analytics.shared.send(AnalyticsEvents.chatListFolderSelect(folderKind: (self.filterValue.tabs.first ?? .allChats) == .allChats ? .allChats : .custom, via: .shortcut))
            updateFilter {
                $0.withUpdatedFilter(nil)
            }
            return .invoked
        }
        if let loomRows, loomRows.highlightedKey != nil, context.layout != .minimisize {
            loomRows.highlight(nil)
            return .invoked
        }
        return super.escapeKeyAction()
    }
    
    
    public init(_ context: Context, modal:Bool = false, mode: PeerListMode = .plain) {
        
        if mode == .plain {
            self.subContext = context.engine.payments.peerStarsSubscriptionsContext(starsContext: nil, missingBalance: true)
        } else {
            self.subContext = nil
        }
        
        self.downloadsSummary = DownloadsSummary(accountFetchManager(for: context) as! FetchManagerImpl, context: context)
        let searchOptions:AppSearchOptions
        switch mode {
        case .savedMessagesChats:
            searchOptions = [.messages, .chats]
        default:
            searchOptions = [.messages, .chats]
        }
        super.init(context, followGlobal: !modal, mode: mode, searchOptions: searchOptions)
        
        switch mode {
        case .plain, .filter:
            self.analyticsScreen = .chatList
        case let .folder(groupId):
            if groupId == .archive {
                self.analyticsScreen = .chatListArchive
            } else {
                self.analyticsScreen = .chatList
            }
        case .forum:
            self.analyticsScreen = .chatForumTopics
        case .savedMessagesChats:
            self.analyticsScreen = .chatSavedChats
        case .community:
            break
        }
    }

    private func pulseFocus(on item: ChatListRowItem) {
        loomRows?.pulseFocus(ChatListLoomRows.key(item.entryId))
    }

    public override func selectionWillChange(row:Int, item:ChatListRow, byClick: Bool) -> Bool {
        if item is AIChatListRowItem, context.bindings.rootNavigation().modalAction != nil {
            return false
        }
        if let row = item as? ChatListRowItem, let chat = context.bindings.rootNavigation().controller as? ChatController<Context> {
            let key = ChatListLoomRows.key(row.entryId)
            let reselect: () -> Void = { [weak self] in
                self?.openLoomRow(key)
            }
            if !chat.confirmDiscardRecordingIfNeeded(confirmed: reselect) {
                return false
            }
        }
        if let item = item as? ChatListRowItem, let peer = item.peer, let modalAction = context.bindings.rootNavigation().modalAction {
            if !modalAction.isInvokable(for: peer) {
                modalAction.alertError(for: peer, with: item.context.window)
                return false
            }
            modalAction.afterInvoke()
            
            if let modalAction = modalAction as? ChatListForwardAction {
                if item.peerId == context.peerId {
                    _ = Sender.forwardMessages(messageIds: modalAction.messages.map { $0.id }, context: context, peerId: context.peerId, replyId: nil, threadId: nil).start()
                    _ = showModalSuccess(for: item.context.window, icon: theme.icons.successModalProgress, delay: 1.0).start()
                    navigationController?.removeModalAction()
                    return false
                }
            }
            
        }
        if let item = item as? ChatListRowItem {
            if let peer = item.peer, peer.isCommunity {
                if byClick, let controller = CommunityListLoomController(context, communityId: peer.id) {
                    pulseFocus(on: item)
                    //TODO: Temporary solution until Community pushes can detach the tied forum without navigating back first.
                    if navigationController?.controller !== self {
                        navigationController?.back(animated: false)
                    }
                    navigationController?.push(controller)
                }
                return false
            } else if item.groupId != .root {
                if byClick {
                    pulseFocus(on: item)
                    open(with: item.entryId, initialAction: nil, addition: false)
                }
                return false
            } else if item.isForum {
                if byClick {
                    open(with: item.entryId, initialAction: nil, addition: false, openAsTopics: item.displayAsTopics)
                    return false
                } else {
                    return true
                }
            } else if item.peerId == context.peerId, item.displayAsTopics {
                if byClick {
                    pulseFocus(on: item)
                    open(with: item.entryId, initialAction: nil, addition: false, openAsTopics: item.displayAsTopics)
                    return false
                } else {
                    return true
                }
            }
            if let peerId = item.peerId {
                let external = ChatListUIHooks.shared.externalContext(peerId, context.account.id)
                if external != nil {
                    open(with: item.entryId, initialAction: nil, addition: false, openAsTopics: item.displayAsTopics)
                    return false
                }
            }
        }
        if item is ChatListSystemDeprecatedItem {
            return false
        }
        if item is SuspiciousAuthRowItem {
            return false
        }
        return true
    }
    
   
    
    public override  func selectionDidChange(row:Int, item:ChatListRow, byClick:Bool, isNew:Bool) -> Void {
        let navigation = context.bindings.rootNavigation()
        let instantSelection = row == -1 && loomRows != nil
        if let item = item as? ChatListRowItem {
            if !isNew, let controller = navigation.controller as? ChatController<Context>, !(item.isForum && !item.isTopic) {
                switch controller.mode {
                case .history, .thread, .customChatContents, .customLink, .preview:
                    if let modalAction = navigation.modalAction {
                        navigation.controller.invokeNavigation(action: modalAction)
                    }
                    if controller.chatInteraction.mode.isSavedMessagesThread {
                        navigation.removeUntil(ChatController<Context>.self)
                        let controller = navigation.first {
                            $0.className == NSStringFromClass(ChatController<Context>.self)
                        }
                        if let controller = controller {
                            navigation.push(controller, !instantSelection)
                        }
                    } else {
                        controller.clearReplyStack()
                        controller.scrollUpOrToUnread()
                    }
                case .scheduled, .pinned:
                    navigation.back(animated: !instantSelection)
                }
                
            } else {
                
                let context = self.context
                                
                AppActions.perform(.chatListUpdateGlobalPeer, context, ())
                
                let initialAction: ChatInitialAction?
                
                switch item.pinnedType {
                case let .ad(info):
                    initialAction = .ad(info.promoInfo.content)
                default:
                    initialAction = nil
                }
                
                open(with: item.entryId, initialAction: initialAction, addition: false, openAsTopics: item.displayAsTopics, instantSelection: instantSelection)
                
            }
        }
    }
    public override var supportSwipes: Bool {
        guard let window = self.window else {
            return false
        }
        let point = window.mouseLocationOutsideOfEventStream
        let hitTestView = self.genericView.hitTest(self.genericView.convert(point, from: nil))
        return hitTestView?.enclosingHorizontalScrollConsumer(atWindowPoint: point) == nil
    }
  
}
