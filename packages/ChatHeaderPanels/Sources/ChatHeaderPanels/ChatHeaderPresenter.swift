import ChatCore
import ChatPermissions
import Postbox
import TelegramCore
import ChatModeTypes
import HTMLBubbles
import HiddenChats
import InAppSettings
import TelegramCallsCore
import TelegramContext
import TelegramUtils

public struct ChatControllerHeaderState : Equatable {
    public var storyState: PeerExpiringStoryListContext.State?
    public var answersAndOnline: ChatTitleCounters = .init()
    public var monoforumState: MonoforumUIState?

    public init(storyState: PeerExpiringStoryListContext.State? = nil, answersAndOnline: ChatTitleCounters = .init(), monoforumState: MonoforumUIState? = nil) {
        self.storyState = storyState
        self.answersAndOnline = answersAndOnline
        self.monoforumState = monoforumState
    }
}

public enum ChatHeaderPresenter {
    public static func historyPresentation(
        _ presentation: ChatPresentationInterfaceState, peerView: PeerView?,
        showsAsStranger: Bool, peerId: PeerId, mode: ChatMode, context: any AccountContextProtocol,
        pinnedMessage: ChatPinnedMessage?,
        titlePeerView: PeerView,
        groupCallData: GroupCallPanelData?,
        attachItems: [AttachMenuBot],
        threadInfo: MessageHistoryThreadData?,
        sidebarState: MonoforumUIState?,
        savedMessageTags: ([SavedMessageTags.Tag], [Int64 : TelegramMediaFile]),
        accountPeer: Peer?,
        displaySavedChatsAsTopics: Bool,
        shortcuts: ShortcutMessageList?,
        connectedBot: ChatBotManagerData?,
        playedMessageEffects: [MessageId]?,
        adMessage: Message?,
        starsState: StarsContext.State?,
        monoforumTopics: [EngineChatList.Item]?,
        globalNotificationSettings: GlobalNotificationSettings
    ) -> ChatPresentationInterfaceState {
        guard let peerView, let peer = peerView.peers[peerView.peerId], let mainPeer = peerViewMainPeer(peerView) else {
            return presentation
        }

        var present = presentation.updatedPeer { _ in showsAsStranger ? hiddenChatsStrangerPeer(peer) : peer }
            .updatedMainPeer(showsAsStranger ? hiddenChatsStrangerPeer(mainPeer) : mainPeer)
            .withUpdatedStarsState(starsState)

        let cached = peerView.cachedData
        let userData = cached as? CachedUserData
        let channelData = cached as? CachedChannelData
        let groupData = cached as? CachedGroupData
        let discussionGroupId = linkedDiscussionGroupId(peer: mainPeer, cachedData: cached)

        if let secretChat = peer as? TelegramSecretChat {
            let timeout = secretChat.messageAutoremoveTimeout.map(CachedPeerAutoremoveTimeout.Value.init(peerValue:))
            present = present.withUpdatedMessageSettings(timeout: .known(timeout), reactions: present.allowedReactions)
        } else {
            present = applyingMessageSettings(present, cached: cached, showsAsStranger: showsAsStranger)
        }

        var removePaidMessageFeeData: ChatPresentationInterfaceState.RemovePaidMessageFeeData?
        if let titlePeer = peerViewMainPeer(titlePeerView), let threadInfo = threadInfo, !threadInfo.isMessageFeeRemoved,
           let channel = peer as? TelegramChannel, let amount = channel.sendPaidMessageStars, channel.isMonoForum,
           let linkedId = channel.linkedMonoforumId, let mainChannel = peerView.peers[linkedId] as? TelegramChannel, mainChannel.hasPermission(.sendSomething) {
            removePaidMessageFeeData = .init(peer: .init(titlePeer), amount: amount)
        }

        let sidebarMode = peerId == context.peerId || (peer as? TelegramChannel)?.flags.contains(.isMonoforum) == true || (peer as? TelegramChannel)?.flags.contains(.displayForumAsSidebar) == true
        let currentMonoforumState: MonoforumUIState? = (peer as? TelegramUser)?.botInfo?.flags.contains(.displayForumAsSidebar) == true ? .vertical : sidebarState
        let monoforumState = ChatSidebarKind.resolvedMonoforumState(topicListAvailable: monoforumTopics != nil, currentState: currentMonoforumState, savedState: FastSettings.monoforumState(peerId), sidebarMode: sidebarMode)
        let contactStatus: ChatPeerStatus?
        if let userData {
            contactStatus = ChatPeerStatus(canAddContact: !peerView.peerIsContact, peerStatusSettings: userData.peerStatusSettings)
        } else if let channelData {
            contactStatus = ChatPeerStatus(canAddContact: false, peerStatusSettings: channelData.peerStatusSettings)
        } else if let groupData {
            contactStatus = ChatPeerStatus(canAddContact: false, peerStatusSettings: groupData.peerStatusSettings)
        } else {
            contactStatus = (cached as? CachedSecretChatData).map {
                ChatPeerStatus(canAddContact: !peerView.peerIsContact, peerStatusSettings: $0.peerStatusSettings)
            }
        }

        var pin = pinnedMessage
        if pin == nil, mode == .history, !showsAsStranger, presentation.chatLocation.threadId == nil,
           let id = channelData?.pinnedMessageId ?? groupData?.pinnedMessageId ?? userData?.pinnedMessageId,
           id.peerId == peerId, let message = peerView.messages[id], ChatHeaderPanelHeights.current.size("stackedPin") > 0 {
            pin = ChatPinnedMessage(messageId: id, message: message, others: [id], isLatest: true)
        }
        let groupCache: CachedPeerData? = switch mode {
        case .history, .thread, .customChatContents: cached
        default: nil
        }
        present = applyingGroupSettings(present, cached: groupCache, peer: peer, callData: groupCallData, hideChannelCall: mode.isThreadMode)
        present = applyingPeerControls(present, cached: cached, channel: mainPeer as? TelegramChannel, peerId: peerId, context: context)

        if let notificationSettings = peerView.notificationSettings as? TelegramPeerNotificationSettings {
            present = present.updatedNotificationSettings(notificationSettings, mutedByDefault: !globalNotificationSettings.postboxAccessor.defaultIncludePeer(peer))
        }
        present = present.withUpdatedHeader(
            pinnedMessage: pin, accountPeer: accountPeer,
            savedMessageTags: .init(tags: savedMessageTags.0, files: savedMessageTags.1),
            displaySavedChatsAsTopics: displaySavedChatsAsTopics,
            attachItems: attachItems, shortcuts: shortcuts, connectedBot: connectedBot,
            playedMessageEffects: playedMessageEffects ?? [],
            adMessage: peer.isBot ? adMessage : present.adMessage,
            discussionGroupId: discussionGroupId, peerStatus: contactStatus,
            presence: peerView.peerPresences[peerView.peerId] as? TelegramUserPresence,
            monoforumState: monoforumState,
            monoforumTopics: monoforumTopics ?? [],
            removePaidMessageFeeData: removePaidMessageFeeData
        )

        if let contents = mode.customChatContents as? HTMLDemoChatContents {
            present = present.updateBotMenu { current in
                return ChatPresentationInterfaceState.BotMenu(commands: contents.botCommands, revealed: current?.revealed ?? false, menuButton: .commands)
            }
        }

        present = present.withUpdatedCachedData(peerView.cachedData)
        return present.withUpdatedThreadInfo(threadInfo)
    }

    public static func applyingGroupSettings(_ presentation: ChatPresentationInterfaceState, cached: CachedPeerData?, peer: Peer?, callData: GroupCallPanelData?, hideChannelCall: Bool = false, initial: Bool = false) -> ChatPresentationInterfaceState {
        let channel = cached as? CachedChannelData
        let group = cached as? CachedGroupData
        if initial, channel == nil, group == nil { return presentation }
        let call = group?.activeCall ?? (hideChannelCall ? nil : channel?.activeCall)
        var result = presentation.updatedGroupCall { current in
            call.map { ChatActiveGroupCallInfo(activeCall: $0, data: callData, callJoinPeerId: channel?.callJoinPeerId ?? group?.callJoinPeerId, joinHash: current?.joinHash, isLive: peer?.isGigagroup == true || peer?.isChannel == true) }
        }.withUpdatedInviteRequestsPending(channel?.inviteRequestsPending ?? group?.inviteRequestsPending)
        if !initial || channel != nil {
            result = result.withUpdatedCurrentSendAsPeerId(channel?.sendAsPeerId).withUpdatedIsNotAccessible(channel?.isNotAccessible ?? false)
        }
        return result
    }

    public static func applyingMessageSettings(_ presentation: ChatPresentationInterfaceState, cached: CachedPeerData?, showsAsStranger: Bool) -> ChatPresentationInterfaceState {
        switch cached {
        case let user as CachedUserData:
            return presentation.withUpdatedMessageSettings(timeout: showsAsStranger ? .known(nil) : user.autoremoveTimeout, reactions: presentation.allowedReactions)
        case let channel as CachedChannelData:
            return presentation.withUpdatedMessageSettings(timeout: channel.autoremoveTimeout, reactions: channel.reactionSettings.knownValue?.allowedReactions)
        case let group as CachedGroupData:
            return presentation.withUpdatedMessageSettings(timeout: group.autoremoveTimeout, reactions: group.reactionSettings.knownValue?.allowedReactions)
        default:
            return presentation
        }
    }

    public static func applyingPeerControls(_ presentation: ChatPresentationInterfaceState, cached: CachedPeerData?, channel: TelegramChannel?, peerId: PeerId, context: any AccountContextProtocol) -> ChatPresentationInterfaceState {
        if let user = cached as? CachedUserData {
            return presentation.withUpdatedBlocked(user.isBlocked)
                .withUpdatedCanPinMessage(user.canPinMessages || context.peerId == peerId)
                .updateBotMenu { current in
                    user.botInfo.map { .init(commands: $0.commands, revealed: current?.revealed ?? false, menuButton: $0.menuButton) }
                }
        }
        guard let data = cached as? CachedChannelData, let channel else { return presentation }
        return presentation.updateSlowMode { previous in
            guard case let .group(info) = channel.info, info.flags.contains(.slowModeEnabled),
                  channel.adminRights == nil, !channel.flags.contains(.isCreator), !canBypassChatRestrictions(data) else { return nil }
            let value = (previous ?? SlowMode()).withUpdatedValidUntil(data.slowModeValidUntilTimestamp)
            guard let timeout = data.slowModeValidUntilTimestamp else { return value }
            return value.withUpdatedTimeout(timeout > context.timestamp ? timeout - context.timestamp : nil)
        }
    }
}
