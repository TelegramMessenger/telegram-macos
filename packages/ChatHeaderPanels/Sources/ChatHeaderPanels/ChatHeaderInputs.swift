import ChatCore
import ChatHistoryModel
import ChatModeTypes
import ChatPermissions
import HiddenChats
import InAppSettings
import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore
import TelegramUtils

public struct ChatHeaderInputs {
    public var isOwnChat = false
    public var peer: EngineRawPeerView?
    public var titlePeer: EngineRawPeerView?
    public var stories: PeerExpiringStoryListContext.State?
    public var counters = ChatTitleCounters()
    public var pinned: ChatPinnedMessage?
    public var groupCall: GroupCallPanelData?
    public var attachItems: [AttachMenuBot] = []
    public var topic: EngineMessageHistoryThreadData?
    public var isGeneralTopicClosed = false
    public var topics: [EngineChatList.Item]?
    public var savedTopicLayout = MonoforumUIState.vertical
    public var savedTags = SavedMessageTagsValue(tags: [], files: [:])
    public var account: EnginePeer?
    public var senders: [SendAsPeer]?
    public var savedChatsAsTopics = false
    public var shortcuts: ShortcutMessageList?
    public var connectedBot: ChatBotManagerData?
    public var playedEffects: [EngineMessage.Id]?
    public var ad: EngineMessage?
    public var stars: StarsContext.State?
    public var notifications = GlobalNotificationSettings.defaultSettings
    public var translate: ChatLiveTranslateContext.State?
    public var hasScheduled = false
    public var sending: [EngineMessage.Id] = []

    public init() {}

    public var isCopyProtected: Bool {
        guard let view = peer, let peer = view.peers[view.peerId] else { return false }
        return peer.isCopyProtected(cachedData: view.cachedData)
    }

    public var topicLayout: MonoforumUIState? {
        let main = peer.flatMap(peerViewMainPeer)
        let fillsSidebar = (main as? TelegramChannel).map { !$0.flags.isDisjoint(with: [.isMonoforum, .displayForumAsSidebar]) } ?? false
        let isBotColumn = (main as? TelegramUser)?.botInfo?.flags.contains(.displayForumAsSidebar) == true
        return ChatSidebarKind.resolvedMonoforumState(topicListAvailable: topics != nil, currentState: isBotColumn ? .vertical : nil,
                                                      savedState: savedTopicLayout, sidebarMode: isOwnChat || fillsSidebar)
    }

    private var sendAsPeers: [SendAsPeer]? {
        guard let senders, let account, let channel = peer.flatMap(peerViewMainPeer) as? TelegramChannel else { return nil }
        let all = (channel.hasPermission(.canBeAnonymous) ? [] : [SendAsPeer(peer: account, subscribers: nil, isPremiumRequired: false)]) + senders
        return all.count == 1 && all[0].peer.id == account.id ? [] : all
    }

    public func presentation(from current: ChatPresentationInterfaceState, mode: ChatMode, showsAsStranger: Bool, timestamp: Int32) -> ChatPresentationInterfaceState {
        guard let view = peer, let peer = view.peers[view.peerId], let mainPeer = peerViewMainPeer(view) else { return current }
        let user = view.cachedData as? CachedUserData, channel = view.cachedData as? CachedChannelData, isDisguised = showsAsStranger && mode != .scheduled && mode != .pinned
        return current.updatingHeader { header in
            header.cachedData = view.cachedData
            header.threadInfo = topic
            header.isGeneralTopicClosed = isGeneralTopicClosed
            header.translateState = translate.map(ChatPresentationInterfaceState.TranslateState.init)
            header.sendAsPeers = sendAsPeers
            header.peer = isDisguised ? (peer as? TelegramChannel).map(hiddenChatsStrangerChannel) ?? peer : peer
            header.mainPeer = isDisguised ? (mainPeer as? TelegramChannel).map(hiddenChatsStrangerChannel) ?? mainPeer : mainPeer
            switch mode {
            case .scheduled:
                header.hasPendingSend = !sending.isEmpty
                header.canPinMessage = isOwnChat
                if let channel { header.currentSendAsPeerId = channel.sendAsPeerId }
            case .pinned:
                header.pinnedMessageId = pinned
                header.canPinMessage = user?.canPinMessages ?? true || isOwnChat
            case .history, .thread, .preview, .customChatContents, .customLink:
                applySettings(to: &header, view: view, peer: peer, showsAsStranger: showsAsStranger, timestamp: timestamp)
                applyGroup(to: &header, mode: mode, peer: peer, channel: channel, group: view.cachedData as? CachedGroupData)
                applyPanels(to: &header, view: view, peer: peer, mainPeer: mainPeer, showsPeerPin: mode == .history && !showsAsStranger && current.chatLocation.threadId == nil)
                if let menu = mode.customChatContents?.menuCommands {
                    header.botMenu = .init(commands: menu.commands, revealed: header.botMenu?.revealed ?? false, menuButton: .commands)
                }
            }
        }
    }

    private func applySettings(to header: inout ChatPresentationInterfaceState.Header, view: EngineRawPeerView, peer: EngineRawPeer, showsAsStranger: Bool, timestamp: Int32) {
        header.starsState = stars
        header.hasScheduled = hasScheduled
        if let settings = view.notificationSettings as? TelegramPeerNotificationSettings {
            header.notificationSettings = settings
            header.mutedByDefault = !notifications.postboxAccessor.defaultIncludePeer(peer)
        }
        switch view.cachedData {
        case let user as CachedUserData:
            header.isBlocked = user.isBlocked
            header.canPinMessage = user.canPinMessages || isOwnChat
            header.botMenu = user.botInfo.map { .init(commands: $0.commands, revealed: header.botMenu?.revealed ?? false, menuButton: $0.menuButton) }
            header.messageSecretTimeout = showsAsStranger ? .known(nil) : user.autoremoveTimeout
        case let data as CachedChannelData:
            header.messageSecretTimeout = data.autoremoveTimeout
            header.allowedReactions = data.reactionSettings.knownValue?.allowedReactions
            guard (peerViewMainPeer(view) as? TelegramChannel)?.isRestrictedBySlowmode == true, !canBypassChatRestrictions(data) else { return header.slowMode = nil }
            let limit = data.slowModeValidUntilTimestamp
            header.slowMode = SlowMode(validUntil: limit, timeout: limit.map { max($0, timestamp) - timestamp }, sendingIds: sending)
        case let group as CachedGroupData:
            header.messageSecretTimeout = group.autoremoveTimeout
            header.allowedReactions = group.reactionSettings.knownValue?.allowedReactions
        default:
            break
        }
        if let secret = peer as? TelegramSecretChat {
            header.messageSecretTimeout = .known(secret.messageAutoremoveTimeout.map(CachedPeerAutoremoveTimeout.Value.init(peerValue:)))
        }
    }

    private func applyGroup(to header: inout ChatPresentationInterfaceState.Header, mode: ChatMode, peer: EngineRawPeer, channel: CachedChannelData?, group: CachedGroupData?) {
        let isShown = mode != .preview && mode.customChatLink == nil, joinHash = header.groupCall?.joinHash
        let channel = isShown ? channel : nil, group = isShown ? group : nil
        header.groupCall = (group?.activeCall ?? (mode.isThreadMode ? nil : channel?.activeCall)).map {
            ChatActiveGroupCallInfo(activeCall: $0, data: groupCall, callJoinPeerId: channel?.callJoinPeerId ?? group?.callJoinPeerId,
                                    joinHash: joinHash, isLive: peer.isGigagroup || peer.isChannel)
        }
        header.inviteRequestsPending = channel?.inviteRequestsPending ?? group?.inviteRequestsPending
        header.currentSendAsPeerId = channel?.sendAsPeerId
        header.isNotAccessible = channel?.isNotAccessible ?? false
    }

    private func applyPanels(to header: inout ChatPresentationInterfaceState.Header, view: EngineRawPeerView, peer: EngineRawPeer, mainPeer: EngineRawPeer, showsPeerPin: Bool) {
        var status: (canAdd: Bool, settings: PeerStatusSettings?)?, pinnedId: EngineMessage.Id?
        switch view.cachedData {
        case let user as CachedUserData: (status, pinnedId) = ((!view.peerIsContact, user.peerStatusSettings), user.pinnedMessageId)
        case let channel as CachedChannelData: (status, pinnedId) = ((false, channel.peerStatusSettings), channel.pinnedMessageId)
        case let group as CachedGroupData: (status, pinnedId) = ((false, group.peerStatusSettings), group.pinnedMessageId)
        default: break
        }
        header.pinnedMessageId = pinned
        if pinned == nil, showsPeerPin, let id = pinnedId, id.peerId == view.peerId, let message = view.messages[id], case let .record(metrics) = LoomSkinHost.chatMetrics(for: "chat.screen"), metrics["panelInset"]?.asFiniteDouble == 0 {
            header.pinnedMessageId = ChatPinnedMessage(messageId: id, message: message, others: [id], isLatest: true)
        }
        header.removePaidMessageFeeData = nil
        if let payer = peerViewMainPeer(titlePeer ?? view), let topic, !topic.isMessageFeeRemoved, let channel = peer as? TelegramChannel, channel.isMonoForum,
           let amount = channel.sendPaidMessageStars, let owner = channel.linkedMonoforumId.flatMap({ view.peers[$0] }) as? TelegramChannel, owner.hasPermission(.sendSomething) {
            header.removePaidMessageFeeData = .init(peer: .init(payer), amount: amount)
        }
        header.accountPeer = account?._asPeer()
        header.savedMessageTags = savedTags
        header.displaySavedChatsAsTopics = savedChatsAsTopics
        header.attachItems = attachItems
        header.shortcuts = shortcuts
        header.connectedBot = connectedBot
        header.playedMessageEffects = playedEffects ?? []
        if peer.isBot { header.adMessage = ad?._asMessage() }
        header.discussionGroupId = linkedDiscussionGroupId(peer: mainPeer, cachedData: view.cachedData)
        header.peerStatus = status.map { ChatPeerStatus(canAddContact: $0.canAdd, peerStatusSettings: $0.settings) }
        header.presence = view.peerPresences[view.peerId] as? TelegramUserPresence
        header.monoforumState = topicLayout
        header.monoforumTopics = topics ?? []
    }
}
