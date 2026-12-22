import ChatPermissions
import Postbox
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
import TelegramCallsCore
import MediaRecorder
import InputDataUI
import InputView

extension ChatEditState {
    var hasCaptionedMedia: Bool {
        return message.media.contains { !($0 is TelegramMediaWebpage) }
    }
}

public final class ChatPinnedMessage: Equatable {
    public let messageId: MessageId
    public let message: Message?
    public let isLatest: Bool
    public let index: Int
    public let totalCount: Int
    public let others:[MessageId]
    public init(messageId: MessageId, message: Message?, others: [MessageId] = [], isLatest: Bool, index:Int = 0, totalCount: Int = 1) {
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
    public let callJoinPeerId: PeerId?
    public var joinHash: String?
    public let isLive: Bool
    public init(activeCall: CachedChannelData.ActiveCall, data: GroupCallPanelData?, callJoinPeerId: PeerId?, joinHash: String?, isLive: Bool) {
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
    public var tag: HistoryViewInputTag?
    public var showAll: Bool = false
    public init(inSearch: Bool, peer: EnginePeer? = nil, query: String? = nil, tag: HistoryViewInputTag? = nil, showAll: Bool = false) {
        self.inSearch = inSearch
        self.peer = peer
        self.query = query
        self.tag = tag
        self.showAll = showAll
    }
}

public enum ChatState : Equatable {

    public enum AdditionIcon : Equatable {
        case gigagroup_info
        case monoforum_suggestion
        case channel_gift

        public func resolve(_ theme: TelegramPresentationTheme) -> CGImage {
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
        public let peerId: PeerId
        public let title: String
        public let isMember: Bool
        public let isMuted: Bool
        public let isInNews: Bool
        public init(peerId: PeerId, title: String, isMember: Bool, isMuted: Bool, isInNews: Bool) {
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
    case recording(ChatRecordingState)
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
    case media
    case photos
    case videos
    case photosAndVideos
    case music
    case polls
    case location

    public var rights: [TelegramChatBannedRightsFlags] {
        switch self {
        case .files:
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

        public func pinnedTranslationResult(for message: Message, accountPeerId: PeerId) -> ChatLiveTranslateContext.State.Result? {
            guard canTranslate, translate else {
                return nil
            }
            let key = ChatLiveTranslateContext.State.Key(id: message.id, toLang: to)
            if message.author?.id == accountPeerId || !message.effectivelyIncoming(accountPeerId) {
                guard translationEligibility[key] == ChatTranslationSource(message) else {
                    return nil
                }
            }
            if message.hasTranslationAttribute(toLang: to) {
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
        public var peer: Peer? { didSet { restrictionInfo = (peer as? TelegramChannel)?.restrictionInfo ?? restrictionInfo } }
        public var mainPeer: Peer?
        public var accountPeer: Peer?
        public var restrictionInfo: PeerAccessRestrictionInfo?
        public var cachedData: CachedPeerData?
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
        public var slowMode: SlowMode?
        public var groupCall: ChatActiveGroupCallInfo?
        public var messageSecretTimeout: CachedPeerAutoremoveTimeout?
        public var allowedReactions: PeerAllowedReactions?
        public var sendAsPeers: [SendAsPeer]?
        public var currentSendAsPeerId: PeerId?
        public var inviteRequestsPending: Int32?
        public var botMenu: BotMenu?
        public var attachItems: [AttachMenuBot] = []
        public var savedMessageTags: SavedMessageTagsValue?
        public var displaySavedChatsAsTopics = false
        public var playedMessageEffects: [MessageId] = []
        public var connectedBot: ChatBotManagerData?
        public var shortcuts: ShortcutMessageList?
        public var adMessage: Message?
        public var discussionGroupId: CachedChannelData.LinkedDiscussionPeerId = .unknown
        public var peerStatus: ChatPeerStatus?
        public var starsState: StarsContext.State?
        public var monoforumState: MonoforumUIState?
        public var monoforumTopics: [EngineChatList.Item] = []
        public var removePaidMessageFeeData: RemovePaidMessageFeeData?

        public static func == (lhs: Header, rhs: Header) -> Bool {
            guard arePeersEqual(lhs.peer, rhs.peer), arePeersEqual(lhs.mainPeer, rhs.mainPeer), arePeersEqual(lhs.accountPeer, rhs.accountPeer),
                  lhs.restrictionInfo == rhs.restrictionInfo, lhs.presence == rhs.presence, lhs.threadInfo == rhs.threadInfo, lhs.isGeneralTopicClosed == rhs.isGeneralTopicClosed, lhs.translateState == rhs.translateState,
                  lhs.pinnedMessageId == rhs.pinnedMessageId, lhs.canPinMessage == rhs.canPinMessage, lhs.isBlocked == rhs.isBlocked,
                  lhs.isNotAccessible == rhs.isNotAccessible, lhs.hasScheduled == rhs.hasScheduled, lhs.slowMode == rhs.slowMode, lhs.groupCall == rhs.groupCall,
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
    public var peer: Peer? { header.peer }
    public var mainPeer: Peer? { header.mainPeer }
    public var accountPeer: Peer? { header.accountPeer }
    public var restrictionInfo: PeerAccessRestrictionInfo? { header.restrictionInfo }
    public var cachedData: CachedPeerData? { header.cachedData }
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
    public var currentSendAsPeerId: PeerId? { header.currentSendAsPeerId }
    public var inviteRequestsPending: Int32? { header.inviteRequestsPending }
    public var botMenu: BotMenu? { header.botMenu }
    public var attachItems: [AttachMenuBot] { header.attachItems }
    public var savedMessageTags: SavedMessageTagsValue? { header.savedMessageTags }
    public var displaySavedChatsAsTopics: Bool { header.displaySavedChatsAsTopics }
    public var playedMessageEffects: [MessageId] { header.playedMessageEffects }
    public var connectedBot: ChatBotManagerData? { header.connectedBot }
    public var shortcuts: ShortcutMessageList? { header.shortcuts }
    public var adMessage: Message? { header.adMessage }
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
    public private(set) var keyboardButtonsMessage: Message?
    public private(set) var initialAction: ChatInitialAction?
    public private(set) var historyCount: Int?
    public private(set) var recordingState: ChatRecordingState?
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
    public private(set) var tempPinnedMaxId: MessageId?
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
    
    public func canSendReactions(to peer: Peer) -> Bool {
        let ignoreDefault: Bool
        if peer.id == self.peer?.id, let cachedData = cachedData as? CachedChannelData, let required = cachedData.boostsToUnrestrict, required > 0 {
            ignoreDefault = (cachedData.appliedBoosts ?? 0) >= required
        } else {
            ignoreDefault = false
        }
        return canSendReactionsToPeer(EnginePeer(peer), ignoreDefault: ignoreDefault)
    }
    
    private var channelBoosts: (required: Int32, applied: Int32)? {
        guard let cachedData = cachedData as? CachedChannelData, peer?.isAdmin == false, let required = cachedData.boostsToUnrestrict else {
            return nil
        }
        return (required, cachedData.appliedBoosts ?? 0)
    }

    public var boostNeed: Int32 {
        guard let boosts = channelBoosts, slowMode?.timeout != nil, boosts.required > boosts.applied else {
            return 0
        }
        return boosts.required - boosts.applied
    }

    public var totalBoostNeed: Int32? {
        return channelBoosts.map { $0.required > $0.applied ? $0.required : 0 }
    }

    public var restrictedByBoosts: Bool {
        return (channelBoosts?.required ?? 0) > 0
    }
    
    public var effectiveInputContext: ChatPresentationInputQuery {
        let current = inputContext
        guard case .contextRequest = current else { return current }
        return inputContextQueryForChatPresentationIntefaceState(self, includeContext: false)
    }
    
    public var canPinMessageInPeer: Bool {
        if let peer = peer as? TelegramChannel, peer.hasPermission(.pinMessages) || (peer.isChannel && peer.hasPermission(.editAllMessages)) {
            return true
        } else if let peer = peer as? TelegramGroup, peer.canPinMessage {
            return true
        }
        return canPinMessage && !(peer is TelegramSecretChat)
    }
    
    public var canReplyInRestrictedMode: Bool {
        if state == .normal || peer?.isChannel == true {
            return true
        }
        guard case .restricted = state, peer?.isForumOrMonoForum == true, case .history = self.chatMode else { return false }
        return self.chatLocation.threadId == nil
    }
    
    public var sendPaidMessageStars: StarsAmount? {
        if let _sendPaidMessageStars {
            return _sendPaidMessageStars.value > 0 ? _sendPaidMessageStars : nil
        } else if let cachedData = cachedData as? CachedUserData, chatLocation.peerId.namespace != Namespaces.Peer.SecretChat {
            return cachedData.sendPaidMessageStars.flatMap { $0.value > 0 ? $0 : nil }
        } else if let peer = peer as? TelegramChannel, !peer.isAdmin, let stars = peer.sendPaidMessageStars, stars.value > 0 {
            return stars
        } else {
            return nil
        }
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
              let cachedData = cachedData as? CachedChannelData,
              let required = cachedData.boostsToUnrestrict, required > 0,
              required > (cachedData.appliedBoosts ?? 0),
              channel.hasBannedPermission(.banSendText, ignoreDefault: true) == nil else {
            return nil
        }
        return required
    }

    public var inputForSending: ChatTextInputState {
        return textRestriction == nil ? effectiveInput : ChatTextInputState()
    }

    public func canAttach(_ picker: ChatAttachmentPicker) -> Bool {
        switch state {
        case .normal, .editing:
            return picker.rights.contains {
                permissionText(from: peer, for: $0, cachedData: cachedData) == nil
            }
        default:
            return false
        }
    }

    public func attachRestrictionText(_ picker: ChatAttachmentPicker) -> String? {
        switch state {
        case .normal, .editing:
            return picker.rights.lazy.compactMap { permissionText(from: self.peer, for: $0, cachedData: self.cachedData) }.first
        default:
            return nil
        }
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

    private var sendingRestrictionState: ChatState? {
        if let channel = peer as? TelegramChannel, case .group = channel.info, channel.participationStatus == .member, !channel.flags.contains(.isGigagroup) {
            if channel.canSendSomething(ignoreDefault: canBypassChatRestrictions(cachedData)) {
                return nil
            }
            if channel.canSendSomething(ignoreDefault: true),
               let cachedData = cachedData as? CachedChannelData,
               let required = cachedData.boostsToUnrestrict, required > 0,
               required > (cachedData.appliedBoosts ?? 0) {
                return .action(L.boostGroup.chatInputAction, { chatInteraction in
                    chatInteraction.boostToUnrestrict(.unblockText(required))
                }, right: nil, left: nil)
            }
            return .restricted(permissionText(from: channel, for: .banSendText, cachedData: cachedData) ?? L.channel.persmissionDeniedSendMessagesDefaultRestrictedText)
        } else if let group = peer as? TelegramGroup, group.membership == .Member, !group.hasPermission(.sendSomething) {
            return .restricted(permissionText(from: group, for: .banSendText) ?? L.channel.persmissionDeniedSendMessagesDefaultRestrictedText)
        }
        return nil
    }

    public var state: ChatState {
        guard selectionState == nil else { return .selecting }
        if self.peer?.restrictionText(contentSettings) != nil {
            return closeNavigationState
        }

        let hasInteractiveStart: Bool
        if case .start(_, .interactive)? = initialAction {
            hasInteractiveStart = true
        } else {
            hasInteractiveStart = false
        }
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

        if let recordingState = recordingState {
            return .recording(recordingState)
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

        if let peer, peer.maybePremiumRequired, let cachedData = cachedData as? CachedUserData,
           cachedData.flags.contains(.premiumRequired), accountPeer?.isPremium == false {
            return .block(L.chat.inputPremiumRequiredState(peer.compactDisplayTitle))
        }
        if chatLocation.peerId == repliesPeerId {
            return notificationState()
        }

        if let threadId = chatLocation.threadId,
           (chatMode.isSavedMessagesThread && PeerId(threadId) != accountPeer?.id)
           || (chatMode.isThreadMode && chatLocation.peerId == accountPeer?.id) {
            return .action(L.chatInput.openChat, { $0.openInfo(PeerId(threadId), true, nil, nil) }, right: nil, left: nil)
        }

        if case .pinned = chatMode {
            let title = canPinMessageInPeer ? L.chat.pinnedUnpinAll(pinnedMessageId?.totalCount ?? 0) : L.chat.pinnedDontShow
            return .action(title, { $0.pinnedMessagesOpener?.chatInteraction.unpinAllMessages() }, right: nil, left: nil)
        }

        if let peer = peer as? TelegramChannel {
            #if APP_STORE
            if let restrictionInfo = restrictionInfo {
                for rule in restrictionInfo.rules {
                    if rule.appliesTo(platform: "ios", contentSettings: contentSettings ?? .default) {
                        return .action(L.chat.inputClose, { $0.back() }, right: nil, left: nil)
                    }
                }
            }
            #endif

            if peer.flags.contains(.isGigagroup) {
                if peer.participationStatus == .left {
                    return joinChannelState
                } else if peer.adminRights == nil && !peer.groupAccess.isCreator {
                    return notificationState(right: .init(icon: .gigagroup_info, showsHelp: notificationSettings != nil))
                }
            }

            let isInlineForumTopic = chatMode == .history && peer.isForum && chatLocation.threadId != nil
            if chatMode.threadMode != nil || isInlineForumTopic,
               let data = threadInfo, data.isClosed,
               peer.adminRights == nil, !peer.flags.contains(.isCreator), !data.isOwnedByMe {
                return .restricted(L.chat.inputTopicClosed)
            }

            switch chatMode {
            case .thread:
                if peer.participationStatus == .left {
                    return peer.flags.contains(.joinToSend) || chatMode.isTopicMode ? joinChannelState : .normal
                } else if peer.participationStatus == .kicked {
                    return .restricted(L.chat.commentsKicked)
                } else if peer.participationStatus == .member {
                    return sendingRestrictionState ?? .normal
                }

            case .history:
                if peerIsChannelForum(peer) {
                    if chatLocation.threadId == nil, peer.participationStatus == .member, !peer.hasPermission(.manageTopics) {
                        let repliesInChat = interfaceState.replyMessageId?.messageId.peerId == peer.id
                        if repliesInChat, interfaceState.replyMessage?.associatedThreadInfo?.isClosed == true { return .restricted(L.chat.inputTopicClosed) }
                        if !repliesInChat, header.isGeneralTopicClosed { return .restricted(L.chat.inputReplyToAnswer) }
                    }
                } else if peer.isMonoForum, chatLocation.threadId == nil, peer.isAdmin, interfaceState.replyMessage == nil {
                    return .restricted(L.chat.inputReplyToAnswerMonoforumNew)
                }
            default:
                break
            }

            var monoforum: ChatState.AdditionAction? = nil
            var gift: ChatState.AdditionAction? = nil

            if (peer.participationStatus == .left || peer.participationStatus == .kicked), peer.flags.contains(.isMonoforum) {
                return .normal
            }

            if peer.participationStatus == .member, let monoforumId = peer.linkedMonoforumId,
               case let .broadcast(info) = peer.info, info.flags.contains(.hasMonoforum) {
                monoforum = .init(icon: .monoforum_suggestion, action: { interaction, _ in interaction.openMonoforum(monoforumId) })
            }
            if let cachedData = cachedData as? CachedChannelData, cachedData.flags.contains(.starGiftsAvailable) {
                gift = .init(icon: .channel_gift, action: { chatInteraction, morphRegion in
                    if let gifting = LoomScreens.modal("stars.gifting", context: chatInteraction.context, state: ["recipient": .string(String(peer.id.toInt64()))]) {
                        LoomScreens.present(gifting, for: chatInteraction.context.window, source: morphRegion.map { .region($0) } ?? .automatic)
                    }
                })
            }

            let isBroadcast: Bool
            if case .broadcast = peer.info {
                isBroadcast = true
            } else {
                isBroadcast = false
            }

            if peer.participationStatus == .left {
                if isBroadcast {
                    return .newsChannel(.init(peerId: peer.id, title: peer.displayTitle, isMember: false, isMuted: false, isInNews: peer.flags.contains(.isInNews)), right: gift, left: nil)
                }
                return joinChannelState
            } else if peer.participationStatus == .kicked {
                return removeChatState
            } else if !peer.canSendMessage(chatMode.isThreadMode), let notificationSettings = notificationSettings, peer.isChannel {
                if isBroadcast {
                    return .newsChannel(.init(peerId: peer.id, title: peer.displayTitle, isMember: true, isMuted: notificationSettings.isRemovedFromTotalUnreadCount(default: mutedByDefault), isInNews: peer.flags.contains(.isInNews)), right: gift, left: monoforum)
                }
                return notificationState(right: gift, left: monoforum)
            }
        } else if let peer = peer as? TelegramGroup {
            if  peer.membership == .Left {
                return .action(L.chat.inputReturn, { $0.returnGroup() }, right: nil, left: nil)
            } else if peer.membership == .Removed {
                return removeChatState
            }
        } else if let peer = peer as? TelegramSecretChat, let mainPeer = mainPeer {

            switch peer.embeddedState {
            case .terminated:
                return removeChatState
            case .handshake:
                return .restricted(L.chat.inputSecretChatWaitingToUserOnline(mainPeer.compactDisplayTitle))
            default:
                break
            }
        }

        if let peer, !peer.canSendMessage(chatMode.isThreadMode), notificationSettings != nil, peer.isChannel {
            return notificationState()
        }

        if let restriction = sendingRestrictionState {
            return restriction
        }

        if isBlocked == true {
            return .action(L.chat.inputUnblock, { $0.unblock() }, right: nil, left: nil)
        }

        return .normal
    }

    private var closeNavigationState: ChatState {
        .action(L.navigation.close, { $0.context.bindings.rootNavigation().back() }, right: nil, left: nil)
    }

    private var joinChannelState: ChatState {
        .action(L.chat.inputJoin, { $0.joinChannel() }, right: nil, left: nil, accent: true)
    }

    private var removeChatState: ChatState {
        .action(L.chat.inputDelete, { $0.removeAndCloseChat() }, right: nil, left: nil)
    }

    private func notificationState(right: ChatState.AdditionAction? = nil, left: ChatState.AdditionAction? = nil) -> ChatState {
        let isMuted = notificationSettings?.isRemovedFromTotalUnreadCount(default: mutedByDefault) ?? false
        return .action(isMuted ? L.chat.inputUnmute : L.chat.inputMute, { $0.toggleNotifications(nil) }, right: right, left: left)
    }

    public var canScheduleWhenOnline: Bool {
        if case .present? = presence?.status {
            return true
        }
        return false
    }

    public var slowModeMultipleLocked: Bool {
        guard self.slowMode != nil else { return false }
        var groupingKeys = Set<Int64>()
        let forwardCount = self.interfaceState.forwardMessages.filter { $0.groupingKey.map { groupingKeys.insert($0).inserted } ?? true }.count
        let text = inputForSending.inputText
        return forwardCount > 1 || (!text.isEmpty && forwardCount == 1) || text.length > 4096
    }
    
    public var slowModeErrorText: String? {
        if let slowMode = self.slowMode, slowMode.hasLocked {
            return slowMode.errorText
        }
        guard slowModeMultipleLocked else { return nil }
        return inputForSending.inputText.length > 4096 ? L.slowMode.tooLongError : L.slowMode.forwardCommentError
    }
    
    public var abilityToSend:Bool {
        if state == .normal {
            if let suggestPost = interfaceState.suggestPost, suggestPost.amount == nil {
                return false
            }
            if self.slowMode?.hasLocked == true || self.slowModeMultipleLocked {
                return false
            }
            return (!inputForSending.inputText.isEmpty || !interfaceState.forwardMessageIds.isEmpty)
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
        recordingState = state.recordingState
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
            lhs.recordingState == rhs.recordingState,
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

    public func updatedHistory(count: Int?, keyboard: Message?, processed: Bool = false, reply: Bool = false) -> ChatPresentationInterfaceState {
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
    
    public func withRecordingState(_ state:ChatRecordingState) -> ChatPresentationInterfaceState {
         return updating { $0.recordingState = state }
    }
    
    public func withoutRecordingState() -> ChatPresentationInterfaceState {
         return updating { $0.recordingState = nil }
    }
    
    public func withEditMessage(_ message:Message) -> ChatPresentationInterfaceState {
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
    
    public func isSelectedMessageId(_ messageId:MessageId) -> Bool {
        return selectionState?.selectedIds.contains(messageId) == true
    }
    
    public func withUpdatedSelectedMessage(_ messageId: MessageId) -> ChatPresentationInterfaceState {
        withUpdatedSelectedMessages((selectionState?.selectedIds ?? []).union([messageId]))
    }
    
    public func withUpdatedSelectedMessages(_ ids:Set<MessageId>) -> ChatPresentationInterfaceState {
        return updating { $0.selectionState = self.selectionState?.withUpdatedSelectedIds(ids) }
    }
    
    public func withToggledSelectedMessage(_ messageId: MessageId) -> ChatPresentationInterfaceState {
        var selectedIds = self.selectionState?.selectedIds ?? []
        let isSelected = selectedIds.remove(messageId) != nil
        if !isSelected { selectedIds.insert(messageId) }
        
        var selectionState: ChatInterfaceSelectionState = self.selectionState?.withUpdatedSelectedIds(selectedIds) ?? ChatInterfaceSelectionState(selectedIds: selectedIds, lastSelectedId: nil)
        
        if let event = Platform.current.input.nativeEvent, !event.modifierFlags.contains(.shift) {
            let anchor = isSelected ? selectedIds.first(where: { $0 > messageId }) : nil
            selectionState = selectionState.withUpdatedLastSelected(anchor ?? messageId)
        }
        
        return updating { $0.selectionState = selectionState }
    }
    
    public func withSelectedMessages(_ ids: [MessageId]) -> ChatPresentationInterfaceState {
        ids.reduce(self) { current, id in
            current.isSelectedMessageId(id) ? current : current.withToggledSelectedMessage(id)
        }
    }

    public func withRemovedSelectedMessage(_ messageId: MessageId) -> ChatPresentationInterfaceState {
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
    
    public func withUpdatedTempPinnedMaxId(_ tempPinnedMaxId: MessageId?) -> ChatPresentationInterfaceState {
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
        switch peer {
        case let channel as TelegramChannel:
            if case .broadcast = channel.info { return "channel" }
            return "group"
        case is TelegramGroup:
            return "group"
        case let user as TelegramUser where user.botInfo != nil:
            return "bot"
        default:
            return "secret"
        }
    }
}
