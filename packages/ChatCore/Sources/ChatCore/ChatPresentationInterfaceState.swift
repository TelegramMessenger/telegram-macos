import LoomCore
import ChatPermissions
import HistoryPointer
import TelegramCore
import LoomUI; import PlatformServices
import SwiftSignalKit
import TelegramMedia
import TelegramTheme
import TelegramContext
import TelegramUtils
import InAppSettings
import ChatModeTypes
import ChatHistoryModel
import InputDataUI
import ChatInputText
import TelegramEngineBackend

extension ChatEditState {
    var hasCaptionedMedia: Bool {
        return message.media.contains { !($0 is TelegramMediaWebpage) }
    }
}

public final class ChatPinnedMessage: Equatable {
    public let messageId: EngineMessage.Id
    public let message: EngineRawMessage?
    public let isLatest: Bool
    public let index: Int
    public let totalCount: Int
    public let others:[EngineMessage.Id]
    public init(messageId: EngineMessage.Id, message: EngineRawMessage?, others: [EngineMessage.Id] = [], isLatest: Bool, index:Int = 0, totalCount: Int = 1) {
        self.messageId = messageId
        self.message = message
        self.others = others
        self.isLatest = isLatest
        self.index = index
        self.totalCount = totalCount
    }
    
    public static func ==(lhs: ChatPinnedMessage, rhs: ChatPinnedMessage) -> Bool {
        lhs === rhs || (
            lhs.messageId == rhs.messageId
            && lhs.message?.id == rhs.message?.id
            && lhs.message?.stableVersion == rhs.message?.stableVersion
            && lhs.isLatest == rhs.isLatest
            && lhs.index == rhs.index
            && lhs.totalCount == rhs.totalCount
        )
    }
}

public enum ChatPresentationInputQuery: Equatable {
    case none
    case hashtag(String)
    case mention(query: String, includeRecent: Bool)
    case command(String)
    case contextRequest(addressName: String, query: String)
    case emoji(String, firstWord: Bool)
    case stickers(String)
}

public struct ChatActiveGroupCallInfo: Equatable {
    public var activeCall: CachedChannelData.ActiveCall
    public let data: GroupCallPanelData?
    public let callJoinPeerId: EnginePeer.Id?
    public var joinHash: String?
    public let isLive: Bool
    public init(activeCall: CachedChannelData.ActiveCall, data: GroupCallPanelData?, callJoinPeerId: EnginePeer.Id?, joinHash: String?, isLive: Bool) {
        self.activeCall = activeCall
        self.data = data
        self.callJoinPeerId = callJoinPeerId
        self.joinHash = joinHash
        self.isLive = isLive
    }
}

public struct ChatSearchModeState : Equatable {
    public var inSearch: Bool
    public var peer: EnginePeer?
    public var query: String?
    public var tag: EngineHistoryViewInputTag?
    public var showAll: Bool = false
    public init(inSearch: Bool, peer: EnginePeer? = nil, query: String? = nil, tag: EngineHistoryViewInputTag? = nil, showAll: Bool = false) {
        self.inSearch = inSearch
        self.peer = peer
        self.query = query
        self.tag = tag
        self.showAll = showAll
    }
}

public protocol ChatRecordingHandle: AnyObject {}

public enum ChatState : Equatable {

    public enum AdditionIcon : Equatable {
        case gigagroup_info
        case monoforum_suggestion
        case channel_gift

        public func resolve(_ theme: TelegramPresentationTheme) -> LoomPixelImage {
            switch self {
            case .gigagroup_info:
                return theme.icons[.chat_action_gigagroup_info]
            case .monoforum_suggestion:
                return theme.icons[.chat_action_monoforum]
            case .channel_gift:
                return theme.icons[.chat_action_gift]
            }
        }
    }

    public struct AdditionAction {
        public let icon: AdditionIcon
        public let showsHelp: Bool
        public let action: (ChatInteraction, (() -> ModalMorphRegion?)?) -> Void
        public init(icon: AdditionIcon, showsHelp: Bool = false, action: @escaping (ChatInteraction, (() -> ModalMorphRegion?)?) -> Void = { _, _ in }) {
            self.icon = icon
            self.showsHelp = showsHelp
            self.action = action
        }
    }

    public struct NewsChannelData: Equatable {
        public let peerId: EnginePeer.Id
        public let title: String
        public let isMember: Bool
        public let isMuted: Bool
        public let isInNews: Bool
        public init(peerId: EnginePeer.Id, title: String, isMember: Bool, isMuted: Bool, isInNews: Bool) {
            self.peerId = peerId
            self.title = title
            self.isMember = isMember
            self.isMuted = isMuted
            self.isInNews = isInNews
        }
    }

    case normal
    case selecting
    case block(String)
    case action(String, (ChatInteraction)->Void, right: AdditionAction?, left: AdditionAction?, accent: Bool = false)
    case newsChannel(NewsChannelData, right: AdditionAction?, left: AdditionAction?)
    case botStart(String, (ChatInteraction)->Void)
    case setup(ChatCustomSetupPanel)
    case editing
    case recording(any ChatRecordingHandle)
    case restricted(String)
    case frozen((ChatInteraction)->Void)
}

public func ==(lhs:ChatState, rhs:ChatState) -> Bool {
    switch (lhs, rhs) {
    case (.normal, .normal), (.selecting, .selecting), (.editing, .editing),
         (.recording, .recording), (.frozen, .frozen):
        return true
    case let (.block(lhsText), .block(rhsText)),
         let (.botStart(lhsText, _), .botStart(rhsText, _)),
         let (.restricted(lhsText), .restricted(rhsText)):
        return lhsText == rhsText
    case let (.action(lhsText, _, _, _, lhsAccent), .action(rhsText, _, _, _, rhsAccent)):
        return lhsText == rhsText && lhsAccent == rhsAccent
    case let (.newsChannel(lhsData, lhsRight, lhsLeft), .newsChannel(rhsData, rhsRight, rhsLeft)):
        return lhsData == rhsData && lhsRight?.icon == rhsRight?.icon && lhsLeft?.icon == rhsLeft?.icon
    case let (.setup(lhsPanel), .setup(rhsPanel)):
        return lhsPanel == rhsPanel
    default:
        return false
    }
}

public struct ChatPeerStatus : Equatable {
    public let canAddContact: Bool
    public let peerStatusSettings: PeerStatusSettings?
    public init(canAddContact: Bool, peerStatusSettings: PeerStatusSettings?) {
        self.canAddContact = canAddContact
        self.peerStatusSettings = peerStatusSettings
    }
}

public struct SavedMessageTagsValue : Equatable {
    public let tags: [SavedMessageTags.Tag]
    public let files: [Int64: TelegramMediaFile]
    public init(tags: [SavedMessageTags.Tag], files: [Int64: TelegramMediaFile]) {
        self.tags = tags
        self.files = files
    }
}

public struct ChatBotManagerData : Equatable {
    public let peer: EnginePeer
    public let settings: PeerStatusSettings.ManagingBot
    public init(peer: EnginePeer, settings: PeerStatusSettings.ManagingBot) {
        self.peer = peer
        self.settings = settings
    }
}

public enum ChatAttachmentPicker {
    case files
    case folders
    case media
    case photos
    case videos
    case photosAndVideos
    case music
    case polls
    case location

    public var rights: [TelegramChatBannedRightsFlags] {
        switch self {
        case .files, .folders:
            return [.banSendFiles]
        case .media:
            return [.banSendPhotos, .banSendVideos, .banSendFiles, .banSendMusic, .banSendGifs, .banSendStickers]
        case .photos:
            return [.banSendPhotos]
        case .videos:
            return [.banSendVideos]
        case .photosAndVideos:
            return [.banSendPhotos, .banSendVideos]
        case .music:
            return [.banSendMusic]
        case .polls:
            return [.banSendPolls]
        case .location:
            return [.banSendText]
        }
    }
}

public final class ChatPresentationInterfaceState: Equatable {
    
    public struct BotMenu : Equatable {
        public var commands: [BotCommand]
        public var revealed: Bool
        public var menuButton: BotMenuButton
        public init(commands: [BotCommand], revealed: Bool, menuButton: BotMenuButton) {
            self.commands = commands
            self.revealed = revealed
            self.menuButton = menuButton
        }
        
        public var isEmpty: Bool {
            switch self.menuButton {
            case .webView:
                return false
            case .commands:
                return self.commands.isEmpty
            }
        }
    }
    public struct TranslateState : Equatable {
        public var canTranslate: Bool
        public var translate: Bool
        public var from: String?
        public var to: String
        public var paywall: Bool
        public var tone: TranslationTone = .neutral
        public var result:[ChatLiveTranslateContext.State.Key : ChatLiveTranslateContext.State.Result]
        public var translationEligibility: [ChatLiveTranslateContext.State.Key: ChatTranslationSource]
        public init(canTranslate: Bool, translate: Bool, from: String? = nil, to: String, paywall: Bool, tone: TranslationTone = .neutral, result: [ChatLiveTranslateContext.State.Key : ChatLiveTranslateContext.State.Result], translationEligibility: [ChatLiveTranslateContext.State.Key: ChatTranslationSource] = [:]) {
            self.canTranslate = canTranslate
            self.translate = translate
            self.from = from
            self.to = to
            self.paywall = paywall
            self.tone = tone
            self.result = result
            self.translationEligibility = translationEligibility
        }

        public init(_ state: ChatLiveTranslateContext.State) {
            self.init(canTranslate: state.canTranslate, translate: state.translate, from: state.from, to: state.to, paywall: state.paywall, tone: state.tone, result: state.result, translationEligibility: state.translationEligibility)
        }

        public func pinnedTranslationResult(for message: EngineRawMessage, accountPeerId: EnginePeer.Id) -> ChatLiveTranslateContext.State.Result? {
            guard canTranslate, translate else {
                return nil
            }
            let key = ChatLiveTranslateContext.State.Key(id: message.id, toLang: to)
            if message.author?.id == accountPeerId || !message.effectivelyIncoming(accountPeerId) {
                guard translationEligibility[key] == ChatTranslationSource(message) else {
                    return nil
                }
            }
            if message.attributes.hasTranslationAttribute(toLang: to, poll: message.media.first as? TelegramMediaPoll) {
                return .complete(toLang: to)
            }
            return result[key]
        }
    }
    
    public struct RemovePaidMessageFeeData: Equatable {
        public let peer: EnginePeer
        public let amount: StarsAmount

        public init(peer: EnginePeer, amount: StarsAmount) {
            self.peer = peer
            self.amount = amount
        }
    }

    public struct Header: Equatable {
        public var peer: EngineRawPeer? { didSet { restrictionInfo = (peer as? TelegramChannel)?.restrictionInfo ?? restrictionInfo } }
        public var mainPeer: EngineRawPeer?
        public var accountPeer: EngineRawPeer?
        public var restrictionInfo: PeerAccessRestrictionInfo?
        public var cachedData: EngineCachedPeerData?
        public var presence: TelegramUserPresence?
        public var notificationSettings: TelegramPeerNotificationSettings?
        public var mutedByDefault = false
        public var threadInfo: MessageHistoryThreadData?
        public var isGeneralTopicClosed = false
        public var translateState: TranslateState?
        public var pinnedMessageId: ChatPinnedMessage?
        public var canPinMessage = false
        public var isBlocked: Bool?
        public var isNotAccessible = false
        public var hasScheduled = false
        public var hasPendingSend = false
        public var slowMode: SlowMode?
        public var groupCall: ChatActiveGroupCallInfo?
        public var messageSecretTimeout: CachedPeerAutoremoveTimeout?
        public var allowedReactions: PeerAllowedReactions?
        public var sendAsPeers: [SendAsPeer]?
        public var currentSendAsPeerId: EnginePeer.Id?
        public var inviteRequestsPending: Int32?
        public var botMenu: BotMenu?
        public var attachItems: [AttachMenuBot] = []
        public var savedMessageTags: SavedMessageTagsValue?
        public var displaySavedChatsAsTopics = false
        public var playedMessageEffects: [EngineMessage.Id] = []
        public var connectedBot: ChatBotManagerData?
        public var shortcuts: ShortcutMessageList?
        public var adMessage: EngineRawMessage?
        public var discussionGroupId: CachedChannelData.LinkedDiscussionPeerId = .unknown
        public var peerStatus: ChatPeerStatus?
        public var starsState: StarsContext.State?
        public var monoforumState: MonoforumUIState?
        public var monoforumTopics: [EngineChatList.Item] = []
        public var removePaidMessageFeeData: RemovePaidMessageFeeData?

        public static func == (lhs: Header, rhs: Header) -> Bool {
            guard zip([lhs.peer, lhs.mainPeer, lhs.accountPeer], [rhs.peer, rhs.mainPeer, rhs.accountPeer]).allSatisfy({ old, new in old.map { old in new.map(old.isEqual) ?? false } ?? (new == nil) }),
                  lhs.restrictionInfo == rhs.restrictionInfo, lhs.presence == rhs.presence, lhs.threadInfo == rhs.threadInfo, lhs.isGeneralTopicClosed == rhs.isGeneralTopicClosed, lhs.translateState == rhs.translateState,
                  lhs.pinnedMessageId == rhs.pinnedMessageId, lhs.canPinMessage == rhs.canPinMessage, lhs.isBlocked == rhs.isBlocked,
                  lhs.isNotAccessible == rhs.isNotAccessible, lhs.hasScheduled == rhs.hasScheduled, lhs.hasPendingSend == rhs.hasPendingSend, lhs.slowMode == rhs.slowMode, lhs.groupCall == rhs.groupCall,
                  lhs.messageSecretTimeout == rhs.messageSecretTimeout, lhs.allowedReactions == rhs.allowedReactions, lhs.sendAsPeers == rhs.sendAsPeers,
                  lhs.currentSendAsPeerId == rhs.currentSendAsPeerId, lhs.inviteRequestsPending == rhs.inviteRequestsPending, lhs.botMenu == rhs.botMenu,
                  lhs.savedMessageTags == rhs.savedMessageTags, lhs.displaySavedChatsAsTopics == rhs.displaySavedChatsAsTopics,
                  lhs.playedMessageEffects == rhs.playedMessageEffects, lhs.connectedBot == rhs.connectedBot, lhs.shortcuts == rhs.shortcuts,
                  lhs.adMessage == rhs.adMessage, lhs.discussionGroupId == rhs.discussionGroupId, lhs.peerStatus == rhs.peerStatus, lhs.starsState == rhs.starsState,
                  lhs.monoforumState == rhs.monoforumState, lhs.monoforumTopics == rhs.monoforumTopics, lhs.removePaidMessageFeeData == rhs.removePaidMessageFeeData
            else { return false }
            return optionalMatch(lhs.cachedData, rhs.cachedData) { $0.isEqual(to: $1) }
        }
    }

    public private(set) var header = Header()
    public var peer: EngineRawPeer? { header.peer }
    private var actionPeer: EnginePeer? {
        switch peer {
        case let user as TelegramUser: return .user(user)
        case let channel as TelegramChannel: return .channel(channel)
        case let group as TelegramGroup: return .legacyGroup(group)
        case let secret as TelegramSecretChat: return .secretChat(secret)
        case let community as TelegramCommunity: return .community(community)
        default: return nil
        }
    }
    public var mainPeer: EngineRawPeer? { header.mainPeer }
    public var accountPeer: EngineRawPeer? { header.accountPeer }
    public var restrictionInfo: PeerAccessRestrictionInfo? { header.restrictionInfo }
    public var cachedData: EngineCachedPeerData? { header.cachedData }
    public var formerGroup: EnginePeer.Id? { (cachedData as? CachedChannelData)?.migrationReference?.maxMessageId.peerId }
    public var presence: TelegramUserPresence? { header.presence }
    public var notificationSettings: TelegramPeerNotificationSettings? { header.notificationSettings }
    public var mutedByDefault: Bool { header.mutedByDefault }
    public var threadInfo: MessageHistoryThreadData? { header.threadInfo }
    public var translateState: TranslateState? { header.translateState }
    public var pinnedMessageId: ChatPinnedMessage? { header.pinnedMessageId }
    public var canPinMessage: Bool { header.canPinMessage }
    public var isBlocked: Bool? { header.isBlocked }
    public var isNotAccessible: Bool { header.isNotAccessible }
    public var hasScheduled: Bool { header.hasScheduled }
    public var slowMode: SlowMode? { header.slowMode }
    public var groupCall: ChatActiveGroupCallInfo? { header.groupCall }
    public var messageSecretTimeout: CachedPeerAutoremoveTimeout? { header.messageSecretTimeout }
    public var allowedReactions: PeerAllowedReactions? { header.allowedReactions }
    public var sendAsPeers: [SendAsPeer]? { header.sendAsPeers }
    public var currentSendAsPeerId: EnginePeer.Id? { header.currentSendAsPeerId }
    public var inviteRequestsPending: Int32? { header.inviteRequestsPending }
    public var botMenu: BotMenu? { header.botMenu }
    public var attachItems: [AttachMenuBot] { header.attachItems }
    public var savedMessageTags: SavedMessageTagsValue? { header.savedMessageTags }
    public var displaySavedChatsAsTopics: Bool { header.displaySavedChatsAsTopics }
    public var playedMessageEffects: [EngineMessage.Id] { header.playedMessageEffects }
    public var connectedBot: ChatBotManagerData? { header.connectedBot }
    public var shortcuts: ShortcutMessageList? { header.shortcuts }
    public var adMessage: EngineRawMessage? { header.adMessage }
    public var discussionGroupId: CachedChannelData.LinkedDiscussionPeerId { header.discussionGroupId }
    public var peerStatus: ChatPeerStatus? { header.peerStatus }
    public var starsState: StarsContext.State? { header.starsState }
    public var monoforumState: MonoforumUIState? { header.monoforumState }
    public var monoforumTopics: [EngineChatList.Item] { header.monoforumTopics }
    public var removePaidMessageFeeData: RemovePaidMessageFeeData? { header.removePaidMessageFeeData }

    public private(set) var interfaceState: ChatInterfaceState
    public private(set) var chatLocation: ChatLocation
    public private(set) var chatMode: ChatMode
    public private(set) var searchMode: ChatSearchModeState
    public private(set) var inputQueryResult: ChatPresentationInputQueryResult?
    public private(set) var keyboardButtonsMessage: EngineRawMessage?
    public private(set) var initialAction: ChatInitialAction?
    public private(set) var historyCount: Int?
    public private(set) var recording: (any ChatRecordingHandle)?
    public private(set) var urlPreview: (String, TelegramMediaWebpage)?
    public private(set) var selectionState: ChatInterfaceSelectionState? {
        didSet { if selectionState?.selectedIds != oldValue?.selectedIds { canSendSelectionNow = false } }
    }
    public private(set) var canSendSelectionNow = false
    public private(set) var limitConfiguration: LimitsConfiguration
    public private(set) var contentSettings: ContentSettings?
    public private(set) var sidebarEnabled: Bool?
    public private(set) var sidebarShown: Bool?
    public private(set) var layout: SplitViewState?
    public private(set) var isEmojiSection: Bool
    public private(set) var canInvokeBasicActions: (delete: Bool, forward: Bool)
    public private(set) var hidePinnedMessage: Bool = false
    public private(set) var tempPinnedMaxId: EngineMessage.Id?
    public private(set) var reportMode: ReportReasonValue?
    public private(set) var inviteRequestsPendingPeers: [PeerInvitationImportersState.Importer]?
    public private(set) var acknowledgedPaidMessage: Bool = false
    public private(set) var alwaysPaidMessage: Bool = false
    public private(set) var _sendPaidMessageStars: StarsAmount?
    public private(set) var freezeAccount: Int32 = 0
    public private(set) var freezeAccountAppealAddressName: String?

    public var allowPostSuggestion: Bool {
        return isMonoforum && peer?.groupAccess.canManageDirect == false
    }
    
    public var threadedBot: Bool {
        guard let peer, peer.isBot, peer.isForumOrMonoForum else { return false }
        return peer.botInfo?.flags.contains(.forumManagedByUser) == true
    }
    
    public var hasSetDestructiveTimer: Bool {
        guard self.chatMode == .history, self.interfaceState.inputState.inputText.isEmpty else {
            return false
        }
        if self.chatLocation.peerId.namespace == Namespaces.Peer.SecretChat {
            return true
        }
        if case let .known(value)? = self.messageSecretTimeout {
            return value != nil
        }
        return false
    }
    
    public var hasGift: Bool {
        guard let peer, peer.isUser, effectiveInput.inputText.isEmpty else { return false }
        return (cachedData as? CachedUserData)?.flags.contains(.displayGiftButton) == true || peer.id == accountPeer?.id
    }

    public var managedBotNeedsPhoto: Bool {
        guard let cachedData = cachedData as? CachedUserData, cachedData.botManagerId != nil, let user = peer as? TelegramUser else { return false }
        return user.profileImageRepresentations.isEmpty
    }

    public var inputContext: ChatPresentationInputQuery {
        return inputContextQueryForChatPresentationIntefaceState(self, includeContext: true)
    }
    
    public var messageEffect: AvailableMessageEffects.MessageEffect? {
        return self.interfaceState.messageEffect?.effect
    }
    
    public func canSendReactions(to peer: EngineRawPeer) -> Bool {
        return canSendReactionsToPeer(EnginePeer(peer), ignoreDefault: peer.id == self.peer?.id && canBypassChatRestrictions(cachedData))
    }
    
    private var channelBoosts: ChatBoosts? {
        return peer?.isAdmin == false ? ChatBoosts(cachedData) : nil
    }

    public var boostNeed: Int32 {
        return slowMode?.timeout != nil ? channelBoosts?.missing ?? 0 : 0
    }

    public var totalBoostNeed: Int32? {
        return channelBoosts.flatMap { $0.isEnough ? nil : $0.required }
    }

    public var restrictedByBoosts: Bool {
        return channelBoosts != nil
    }
    
    public var effectiveInputContext: ChatPresentationInputQuery {
        let current = inputContext
        guard case .contextRequest = current else { return current }
        return inputContextQueryForChatPresentationIntefaceState(self, includeContext: false)
    }
    
    public var canPinMessageInPeer: Bool {
        return PinnedMessagesPanel.canUnpin(in: actionPeer, allowedInDialog: canPinMessage)
    }
    
    public var canReplyInRestrictedMode: Bool {
        if state == .normal || peer?.isChannel == true {
            return true
        }
        guard case .restricted = state, peer?.isForumOrMonoForum == true, case .history = self.chatMode else { return false }
        return self.chatLocation.threadId == nil
    }
    
    public var sendPaidMessageStars: StarsAmount? {
        if let price = _sendPaidMessageStars { return price.value > 0 ? price : nil }
        return paidMessagePrice(peer: peer, cachedData: cachedData, isSecretChat: chatLocation.peerId.namespace == Namespaces.Peer.SecretChat)
    }
    
    public var paidTextMessageCount: Int {
        sendPaidMessageStars == nil ? 0 : Sender.textMessageCount(inputForSending)
    }

    public var isTopicMode: Bool {
        if let peer = peer, peerIsChannelForum(peer), peer.displayForumAsTabs {
            return chatLocation.threadId != nil
        }
        return chatMode.isTopicMode
    }
    
    public var isMonoforum: Bool {
        return peer?.isMonoForum == true
    }
    
    public var isSelecting: Bool {
        return selectionState != nil
    }

    public var textRestriction: String? {
        return interfaceState.editState == nil ? permissionText(from: peer, for: .banSendText, cachedData: cachedData) : nil
    }

    public var textRestrictionBoosts: Int32? {
        guard textRestriction != nil,
              let channel = peer as? TelegramChannel, case .group = channel.info,
              let boosts = ChatBoosts(cachedData),
              channel.hasBannedPermission(.banSendText, ignoreDefault: true) == nil else {
            return nil
        }
        return boosts.required
    }

    public var inputForSending: ChatTextInputState {
        return textRestriction == nil ? effectiveInput : ChatTextInputState()
    }

    private var takesAttachments: Bool {
        return [ChatState.normal, .editing].contains(state)
    }

    public func canAttach(_ picker: ChatAttachmentPicker) -> Bool {
        return takesAttachments && picker.rights.contains { permissionText(from: peer, for: $0, cachedData: cachedData) == nil }
    }

    public func attachRestrictionText(_ picker: ChatAttachmentPicker) -> String? {
        return takesAttachments ? picker.rights.lazy.compactMap { permissionText(from: self.peer, for: $0, cachedData: self.cachedData) }.first : nil
    }

    public func restrictionText(ifAllBanned rights: [TelegramChatBannedRightsFlags]) -> String? {
        let texts = rights.map { permissionText(from: peer, for: $0, cachedData: cachedData) }
        return texts.contains(nil) ? nil : texts.first ?? nil
    }

    public func sendRefusal(for media: EngineRawMedia? = nil, cachedData newer: EngineCachedPeerData? = nil) -> String? {
        let cachedData = newer ?? cachedData, rights = sendingRights(for: media.map(EngineMedia.init))
        if let text = permissionText(from: peer, forAll: rights, cachedData: cachedData) { return text }
        if peer?.canSend(rights, isThreadMode: chatMode.isThreadMode, threadData: threadInfo, cachedData: cachedData) != false { return nil }
        if case let .restricted(text) = state { return text }
        return L.chatSend.failureChatWriteForbidden
    }

    public var allowedSendingKinds: [String] {
        let kinds: [(TelegramChatBannedRightsFlags, String)] = [
            (.banSendText, "text"),
            (.banSendPhotos, "photo"),
            (.banSendVideos, "video"),
            (.banSendVoice, "voice"),
            (.banSendInstantVideos, "round"),
            (.banSendFiles, "file"),
            (.banSendMusic, "music"),
            (.banSendStickers, "sticker"),
        ]
        return kinds.filter { permissionText(from: peer, for: $0.0, cachedData: cachedData) == nil }.map(\.1)
    }

    public var state: ChatState {
        guard selectionState == nil else { return .selecting }
        if self.peer?.restrictionText(contentSettings) != nil {
            return closeNavigationState
        }

        var hasInteractiveStart = false
        if case .start(_, .interactive)? = initialAction { hasInteractiveStart = true }
        let isInvitedBotChat = ((cachedData as? CachedUserData)?.peerStatusSettings ?? peerStatus?.peerStatusSettings)?.botInviterId != nil
        if ChatBotForumControls.showsStart(
            isBot: (peer as? TelegramUser)?.botInfo != nil,
            isScheduled: chatMode == .scheduled,
            historyCount: historyCount,
            threadId: chatLocation.threadId,
            isBlocked: isBlocked == true,
            hasInteractiveStart: hasInteractiveStart,
            isInvitedBotChat: isInvitedBotChat
        ) {
            if case .start? = initialAction {
                return .botStart(L.chat.inputStartBot, { $0.invokeInitialAction() })
            }
            return .botStart(L.chat.inputStartBot, { $0.startBot() })
        }

        if let recording {
            return .recording(recording)
        }

        if self.interfaceState.editState != nil {
            return .editing
        }
        if interfaceState.themeEditing || chatMode == .preview {
            return .block("")
        }

        if self.freezeAccount != 0, self.peer?.addressName?.lowercased() != self.freezeAccountAppealAddressName {
            return .frozen({ $0.freezeAccountAlert() })
        }

        if case .searchHashtag = chatMode.customChatContents?.kind {
            return closeNavigationState
        }

        if let contents = chatMode.customChatContents, let count = self.historyCount, let limit = contents.messageLimit, count >= limit {
            return .block(contents.kind == .welcomeMessages
                          ? L.welcomeMessage.limitReached(limit)
                          : L.chat.quickReplyMessageLimitReachedText(limit))
        }

        if searchMode.tag != nil {
            return .action(!searchMode.showAll ? L.chat.stateShowOtherMessages : L.chat.stateHideOtherMessages, { chatInteraction in
                chatInteraction.update { current in
                    var search = current.searchMode
                    search.showAll = !search.showAll
                    return current.updatedSearchMode(search)
                }
            }, right: nil, left: nil)
        }

        if let threadId = chatLocation.threadId,
           (chatMode.isSavedMessagesThread && EnginePeer.Id(threadId) != accountPeer?.id)
           || (chatMode.isThreadMode && chatLocation.peerId == accountPeer?.id) {
            return .action(L.chatInput.openChat, { $0.openInfo(EnginePeer.Id(threadId), true, nil, nil) }, right: nil, left: nil)
        }

        if case .pinned = chatMode {
            let unpin: (ChatInteraction) -> Void = { $0.pinnedMessagesOpener?.chatInteraction.unpinAllMessages() }
            switch PinnedMessagesPanel(peer: actionPeer, count: pinnedMessageId?.totalCount ?? 0, allowedInDialog: canPinMessage) {
            case let .unpinAll(count): return .action(L.chat.pinnedUnpinAll(count), unpin, right: nil, left: nil)
            case .hide: return .action(L.chat.pinnedDontShow, unpin, right: nil, left: nil)
            case .close: return closeNavigationState
            }
        }

        #if APP_STORE
        if peer is TelegramChannel, restrictionInfo?.rules.contains(where: { $0.appliesTo(platform: "ios", contentSettings: contentSettings ?? .default) }) == true {
            return .action(L.chat.inputClose, { $0.back() }, right: nil, left: nil)
        }
        #endif

        return state(for: writingAccess.panel(for: actionPeer))
    }

    private var writingAccess: ChatWritingAccess {
        var access = ChatWritingAccess(place: writingPlace)
        access.cachedData = cachedData as? CachedChannelData
        access.isBlocked = isBlocked == true
        access.needsPremium = peer?.maybePremiumRequired == true && accountPeer?.isPremium == false
            && (cachedData as? CachedUserData)?.flags.contains(.premiumRequired) == true
        access.topic = threadInfo
        access.isGeneralTopicClosed = header.isGeneralTopicClosed
        access.replyId = interfaceState.replyMessageId?.messageId
        access.replyTopicClosed = interfaceState.replyMessage.map { $0.associatedThreadInfo?.isClosed == true }
        return access
    }

    private var writingPlace: ChatWritingAccess.Place {
        switch chatMode {
        case .thread: return chatMode.isTopicMode ? .topic : .comments
        case .history: return chatLocation.threadId == nil ? .chat : .topic
        default: return .other
        }
    }

    private func state(for panel: ChatWritingPanel) -> ChatState {
        switch panel {
        case .field:
            return .normal
        case .unblock:
            return .action(L.chat.inputUnblock, { $0.unblock() }, right: nil, left: nil)
        case .premiumOnly:
            return .block(L.chat.inputPremiumRequiredState(peer?.compactDisplayTitle ?? ""))
        case .returnToGroup:
            return .action(L.chat.inputReturn, { $0.returnGroup() }, right: nil, left: nil)
        case .delete:
            return .action(L.chat.inputDelete, { $0.removeAndCloseChat() }, right: nil, left: nil)
        case let .notifications(hasInfo):
            let info = hasInfo ? ChatState.AdditionAction(icon: .gigagroup_info, showsHelp: notificationSettings != nil) : nil
            return .action(isMuted ? L.chat.inputUnmute : L.chat.inputMute, { $0.toggleNotifications(nil) }, right: info, left: nil)
        case let .join(byRequest):
            return .action(byRequest ? L.requestJoin.button : L.chat.inputJoin, { $0.joinChannel() }, right: nil, left: nil, accent: true)
        case let .channel(isMember):
            return channelState(isMember: isMember)
        case let .boost(required):
            return .action(L.boostGroup.chatInputAction, { $0.boostToUnrestrict(.unblockText(required)) }, right: nil, left: nil)
        case let .refused(refusal):
            return .restricted(text(for: refusal))
        }
    }

    private func text(for refusal: ChatWritingPanel.Refusal) -> String {
        switch refusal {
        case .nothingAllowed:
            return permissionText(from: peer, for: .banSendText, cachedData: cachedData) ?? L.channel.persmissionDeniedSendMessagesDefaultRestrictedText
        case .topicClosed: return L.chat.inputTopicClosed
        case .generalTopicClosed: return L.chat.inputReplyToAnswer
        case .onlyAnswers: return L.chat.inputReplyToAnswerMonoforumNew
        case .commentsBlocked: return L.chat.commentsKicked
        case .secretChatWaiting: return L.chat.inputSecretChatWaitingToUserOnline(mainPeer?.compactDisplayTitle ?? "")
        }
    }

    private var isMuted: Bool {
        return PeerMuteRules.isMuted(notificationSettings, byDefault: mutedByDefault, serverNow: PeerMuteRules.serverNow())
    }

    private func channelState(isMember: Bool) -> ChatState {
        guard let channel = peer as? TelegramChannel else { return .normal }
        var monoforum: ChatState.AdditionAction?, gift: ChatState.AdditionAction?
        if isMember, let monoforumId = channel.linkedMonoforumId, case let .broadcast(info) = channel.info, info.flags.contains(.hasMonoforum) {
            monoforum = .init(icon: .monoforum_suggestion, action: { interaction, _ in interaction.openMonoforum(monoforumId) })
        }
        if let cachedData = cachedData as? CachedChannelData, cachedData.flags.contains(.starGiftsAvailable) {
            gift = .init(icon: .channel_gift, action: { chatInteraction, morphRegion in
                if let gifting = LoomScreens.modal("stars.gifting", context: chatInteraction.context, state: ["recipient": .string(String(channel.id.toInt64()))]) {
                    LoomScreens.present(gifting, for: chatInteraction.context.window, source: morphRegion.map { .region($0) } ?? .automatic)
                }
            })
        }
        let data = ChatState.NewsChannelData(peerId: channel.id, title: channel.displayTitle, isMember: isMember, isMuted: isMember && isMuted, isInNews: channel.flags.contains(.isInNews))
        return .newsChannel(data, right: gift, left: monoforum)
    }

    private var closeNavigationState: ChatState {
        .action(L.navigation.close, { $0.context.bindings.rootNavigation().back() }, right: nil, left: nil)
    }

    public var canSchedule: Bool {
        chatSendMenuMode(chatMode) != "other" && peer?.isSecretChat == false && sendPaidMessageStars == nil
    }

    public var canScheduleWhenOnline: Bool {
        if case .present? = presence?.status { true } else { false }
    }

    private var sendingBatch: ChatSendingBatch {
        return ChatSendingBatch(text: inputForSending.inputText, forwardGroups: interfaceState.forwardMessages.map(\.groupingKey))
    }

    public var slowModeMultipleLocked: Bool {
        return slowMode != nil && sendingBatch.slowModeRefusal != nil
    }
    
    public var slowModeErrorText: String? {
        guard let slowMode else { return nil }
        if slowMode.hasLocked { return slowMode.errorText }
        switch sendingBatch.slowModeRefusal {
        case .tooLong: return L.slowMode.tooLongError
        case .several: return L.slowMode.multipleError
        case .forwardWithComment: return L.slowMode.forwardCommentError
        case nil: return nil
        }
    }
    
    public var abilityToSend:Bool {
        if state == .normal {
            if let suggestPost = interfaceState.suggestPost, suggestPost.amount == nil { return false }
            if slowMode?.hasLocked == true || slowModeMultipleLocked { return false }
            return !interfaceState.forwardMessageIds.isEmpty || sendingBatch.hasText
        } else if let editState = interfaceState.editState {
            return editState.hasCaptionedMedia || !effectiveInput.inputText.isEmpty
        }
        
        return false
    }
    
    public var effectiveInput:ChatTextInputState {
        return interfaceState.editState?.inputState ?? interfaceState.inputState
    }
    
    public init(chatLocation: ChatLocation, chatMode: ChatMode) {
        self.interfaceState = ChatInterfaceState()
        self.searchMode = .init(inSearch: false)
        self.isEmojiSection = FastSettings.entertainmentState == .emoji
        self.chatLocation = chatLocation
        self.chatMode = chatMode
        self.canInvokeBasicActions = (delete: false, forward: false)
        self.limitConfiguration = LimitsConfiguration.defaultValue
    }
    
    private init(copying state: ChatPresentationInterfaceState) {
        header = state.header
        interfaceState = state.interfaceState
        chatLocation = state.chatLocation
        chatMode = state.chatMode
        searchMode = state.searchMode
        inputQueryResult = state.inputQueryResult
        keyboardButtonsMessage = state.keyboardButtonsMessage
        initialAction = state.initialAction
        historyCount = state.historyCount
        recording = state.recording
        urlPreview = state.urlPreview
        selectionState = state.selectionState
        canSendSelectionNow = state.canSendSelectionNow
        limitConfiguration = state.limitConfiguration
        contentSettings = state.contentSettings
        sidebarEnabled = state.sidebarEnabled
        sidebarShown = state.sidebarShown
        layout = state.layout
        isEmojiSection = state.isEmojiSection
        canInvokeBasicActions = state.canInvokeBasicActions
        hidePinnedMessage = state.hidePinnedMessage
        tempPinnedMaxId = state.tempPinnedMaxId
        reportMode = state.reportMode
        inviteRequestsPendingPeers = state.inviteRequestsPendingPeers
        acknowledgedPaidMessage = state.acknowledgedPaidMessage
        alwaysPaidMessage = state.alwaysPaidMessage
        _sendPaidMessageStars = state._sendPaidMessageStars
        freezeAccount = state.freezeAccount
        freezeAccountAppealAddressName = state.freezeAccountAppealAddressName
    }

    private func updating(_ change: (ChatPresentationInterfaceState) -> Void) -> ChatPresentationInterfaceState {
        let snapshot = ChatPresentationInterfaceState(copying: self)
        change(snapshot)
        return snapshot
    }

    private static func optionalMatch<T>(_ lhs: T?, _ rhs: T?, by matches: (T, T) -> Bool) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case let (lhs?, rhs?): return matches(lhs, rhs)
        default: return false
        }
    }

    public static func ==(lhs: ChatPresentationInterfaceState, rhs: ChatPresentationInterfaceState) -> Bool {
        if lhs === rhs {
            return true
        }
        guard
            lhs.header == rhs.header,
            lhs.interfaceState == rhs.interfaceState,
            lhs.contentSettings == rhs.contentSettings,
            lhs.freezeAccountAppealAddressName == rhs.freezeAccountAppealAddressName,
            lhs.freezeAccount == rhs.freezeAccount,
            lhs.tempPinnedMaxId == rhs.tempPinnedMaxId,
            lhs.inviteRequestsPendingPeers == rhs.inviteRequestsPendingPeers,
            lhs.limitConfiguration == rhs.limitConfiguration,
            lhs.chatLocation == rhs.chatLocation,
            lhs.chatMode == rhs.chatMode,
            lhs.hidePinnedMessage == rhs.hidePinnedMessage,
            lhs.state == rhs.state,
            lhs.searchMode == rhs.searchMode,
            lhs.sidebarEnabled == rhs.sidebarEnabled,
            lhs.sidebarShown == rhs.sidebarShown,
            lhs.layout == rhs.layout,
            lhs.reportMode == rhs.reportMode,
            lhs.recording === rhs.recording,
            lhs.inputQueryResult == rhs.inputQueryResult,
            lhs.initialAction == rhs.initialAction,
            lhs.historyCount == rhs.historyCount,
            lhs.selectionState == rhs.selectionState, lhs.canSendSelectionNow == rhs.canSendSelectionNow,
            lhs.isEmojiSection == rhs.isEmojiSection,
            lhs.acknowledgedPaidMessage == rhs.acknowledgedPaidMessage,
            lhs.alwaysPaidMessage == rhs.alwaysPaidMessage,
            lhs._sendPaidMessageStars == rhs._sendPaidMessageStars,
            lhs.sendPaidMessageStars == rhs.sendPaidMessageStars,
            optionalMatch(lhs.urlPreview, rhs.urlPreview, by: { left, right in left.0 == right.0 && left.1.isEqual(to: right.1) }),
            optionalMatch(lhs.keyboardButtonsMessage, rhs.keyboardButtonsMessage, by: { left, right in left.id == right.id && left.stableVersion == right.stableVersion }),
            lhs.effectiveInput == rhs.effectiveInput || lhs.inputContext == rhs.inputContext,
            lhs.canInvokeBasicActions == rhs.canInvokeBasicActions
        else {
            return false
        }
        return true
    }

    public func updatingHeader(_ change: (inout Header) -> Void) -> ChatPresentationInterfaceState { updating { change(&$0.header) } }

    public func updatedInterfaceState(_ f: (ChatInterfaceState) -> ChatInterfaceState) -> ChatPresentationInterfaceState {
        return updating { $0.interfaceState = f(self.interfaceState) }
        
    }

    public func updatedHistory(count: Int?, keyboard: EngineRawMessage?, processed: Bool = false, reply: Bool = false) -> ChatPresentationInterfaceState {
        updating { snapshot in
            snapshot.historyCount = count
            snapshot.keyboardButtonsMessage = keyboard
            guard let keyboard else { return }
            if processed {
                snapshot.interfaceState = snapshot.interfaceState.withUpdatedMessageActionsState { $0.withUpdatedProcessedSetupReplyMessageId(keyboard.id) }
            }
            if reply {
                snapshot.interfaceState = snapshot.interfaceState.withUpdatedReplyMessageId(.init(messageId: keyboard.id, quote: nil, innerSubject: nil))
            }
        }
    }

    public func updatedSearchMode(_ searchMode: ChatSearchModeState) -> ChatPresentationInterfaceState {

        return updating { $0.searchMode = searchMode }
    }
    
    public func updatedInputQueryResult(_ f: (ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?) -> ChatPresentationInterfaceState {
        return updating { $0.inputQueryResult = f(self.inputQueryResult) }
    }
    
    public func updatedInitialAction(_ initialAction:ChatInitialAction?) -> ChatPresentationInterfaceState {
        return updating { $0.initialAction = initialAction }
    }
    
    public func withRecordingState(_ state: any ChatRecordingHandle) -> ChatPresentationInterfaceState {
         return updating { $0.recording = state }
    }
    
    public func withoutRecordingState() -> ChatPresentationInterfaceState {
         return updating { $0.recording = nil }
    }
    
    public func withEditMessage(_ message:EngineRawMessage) -> ChatPresentationInterfaceState {
        return self.updatedInterfaceState({$0.withEditMessage(message)})
    }
    
    public func withoutEditMessage() -> ChatPresentationInterfaceState {
        return self.updatedInterfaceState({$0.withoutEditMessage()})
    }
    
    public func withUpdatedEffectiveInputState(_ inputState: ChatTextInputState) -> ChatPresentationInterfaceState {
        return self.updatedInterfaceState({$0.withUpdatedInputState(inputState)})
    }
    
    public func updatedUrlPreview(_ urlPreview: (String, TelegramMediaWebpage)?) -> ChatPresentationInterfaceState {
        return updating { $0.urlPreview = urlPreview }
    }
    
    public func isSelectedMessageId(_ messageId:EngineMessage.Id) -> Bool {
        return selectionState?.selectedIds.contains(messageId) == true
    }
    
    public func withUpdatedSelectedMessage(_ messageId: EngineMessage.Id) -> ChatPresentationInterfaceState {
        withUpdatedSelectedMessages((selectionState?.selectedIds ?? []).union([messageId]))
    }
    
    public func withUpdatedSelectedMessages(_ ids:Set<EngineMessage.Id>) -> ChatPresentationInterfaceState {
        return updating { $0.selectionState = self.selectionState?.withUpdatedSelectedIds(ids) }
    }
    
    public func withToggledSelectedMessage(_ messageId: EngineMessage.Id) -> ChatPresentationInterfaceState {
        var selectedIds = selectionState?.selectedIds ?? []
        let anchor = HistoryPointer.toggleSelection(messageId, in: &selectedIds, anchor: selectionState?.lastSelectedId, event: Platform.current.input.currentEvent)
        return updating { $0.selectionState = ChatInterfaceSelectionState(selectedIds: selectedIds, lastSelectedId: anchor ?? (selectedIds.count == 1 ? selectedIds.first : nil)) }
    }
    
    public func withSelectedMessages(_ ids: [EngineMessage.Id]) -> ChatPresentationInterfaceState {
        ids.reduce(self) { current, id in
            current.isSelectedMessageId(id) ? current : current.withToggledSelectedMessage(id)
        }
    }

    public func withRemovedSelectedMessage(_ messageId: EngineMessage.Id) -> ChatPresentationInterfaceState {
        withUpdatedSelectedMessages((selectionState?.selectedIds ?? []).subtracting([messageId]))
    }
    
    public func withoutSelectionState() -> ChatPresentationInterfaceState {
         return updating { $0.selectionState = nil }
    }
    
    public func withSelectionState() -> ChatPresentationInterfaceState {
         return updating { $0.selectionState = ChatInterfaceSelectionState(selectedIds: [], lastSelectedId: nil) }
    }

    public func withoutInitialAction() -> ChatPresentationInterfaceState {
        return updating { $0.initialAction = nil }
    }
    
    public func withUpdatedIsEmojiSection(_ isEmojiSection:Bool) -> ChatPresentationInterfaceState {
        return updating { $0.isEmojiSection = isEmojiSection }
    }
    
    public func withUpdatedBasicActions(_ canInvokeBasicActions: (delete: Bool, forward: Bool), sendNow: Bool = false) -> ChatPresentationInterfaceState {
        updating {
            $0.canInvokeBasicActions = canInvokeBasicActions
            $0.canSendSelectionNow = sendNow
        }
    }
    
    public func withUpdatedLimitConfiguration(_ limitConfiguration:LimitsConfiguration) -> ChatPresentationInterfaceState {
        return updating { $0.limitConfiguration = limitConfiguration }
    }
    
    public func withUpdatedHidePinnedMessage(_ hidePinnedMessage: Bool) -> ChatPresentationInterfaceState {
        return updating { $0.hidePinnedMessage = hidePinnedMessage }
    }
    
    public func withUpdatedTempPinnedMaxId(_ tempPinnedMaxId: EngineMessage.Id?) -> ChatPresentationInterfaceState {
        return updating { $0.tempPinnedMaxId = tempPinnedMaxId }
    }
    
    public func withUpdatedRepotMode(_ reportMode: ReportReasonValue?) -> ChatPresentationInterfaceState {
        return updating { $0.reportMode = reportMode }
    }
    
    public func withUpdatedInviteRequestsPendingPeers(_ inviteRequestsPendingPeers: [PeerInvitationImportersState.Importer]?) -> ChatPresentationInterfaceState {
        return updating { $0.inviteRequestsPendingPeers = inviteRequestsPendingPeers }
    }
    
    public func withUpdatedContentSettings(_ contentSettings: ContentSettings?) -> ChatPresentationInterfaceState {
        return updating { $0.contentSettings = contentSettings }
    }
    
    public func withUpdatedAcknowledgedPaidMessage(_ acknowledgedPaidMessage: Bool) -> ChatPresentationInterfaceState {
        return updating { $0.acknowledgedPaidMessage = acknowledgedPaidMessage }
    }
    
    public func withUpdatedAlwaysPaidMessage(_ alwaysPaidMessage: Bool) -> ChatPresentationInterfaceState {
        return updating { $0.alwaysPaidMessage = alwaysPaidMessage }
    }

    public func withUpdatedSendPaidMessageStars(_ sendPaidMessageStars: StarsAmount?) -> ChatPresentationInterfaceState {
        return updating { $0._sendPaidMessageStars = sendPaidMessageStars }
    }
    
    public func withUpdatedFreezeAccount(_ date: Int32, appealAddress: String?) -> ChatPresentationInterfaceState {
        updating {
            $0.freezeAccount = date
            $0.freezeAccountAppealAddressName = appealAddress
        }
    }

    public func withUpdatedChatLocation(_ chatLocation: ChatLocation) -> ChatPresentationInterfaceState {
        return updating { $0.chatLocation = chatLocation }
    }
    
    public func withToggledSidebarEnabled(_ enabled: Bool?) -> ChatPresentationInterfaceState {
        return updating { $0.sidebarEnabled = enabled }
    }

    public func withToggledSidebarShown(_ shown: Bool?) -> ChatPresentationInterfaceState {
        return updating { $0.sidebarShown = shown }
    }
    
}

public extension ChatPresentationInterfaceState {
    var selectionPeerKind: String {
        guard let peer, peer.isCopyProtected(cachedData: cachedData) else { return "secret" }
        if peer is TelegramGroup || peer is TelegramChannel { return peer.isChannel ? "channel" : "group" }
        return peer.isBot ? "bot" : "secret"
    }
}
