import Cocoa
import ChatPermissions
import Postbox
import TelegramCore
import ChatModeTypes
import HTMLBubbles
import HiddenChats
import InAppSettings
import MessageUtils
import TelegramCallsCore
import TelegramContext
import TelegramUtils

struct ChatHeaderPresentationInput {
    let pinnedMessage: ChatPinnedMessage?
    let titlePeerView: PeerView
    let groupCallData: GroupCallPanelData?
    let attachItems: [AttachMenuBot]
    let threadInfo: MessageHistoryThreadData?
    let headerState: ChatControllerHeaderState
    let savedMessageTags: ([SavedMessageTags.Tag], [Int64 : TelegramMediaFile])
    let accountPeer: Peer?
    let displaySavedChatsAsTopics: Bool
    let shortcuts: ShortcutMessageList?
    let connectedBot: ChatBotManagerData?
    let playedMessageEffects: [MessageId]?
    let adMessages: (fixed: Message?, opportunistic: [Message], version: Int)
    let starsState: StarsContext.State?
    let monoforumTopics: [EngineChatList.Item]?
    let globalNotificationSettings: GlobalNotificationSettings
}

enum ChatHeaderPresenter {
    static func historyPresentation(_ presentation: ChatPresentationInterfaceState, peerView: PeerView?, input: ChatHeaderPresentationInput, showsAsStranger: Bool, peerId: PeerId, mode: ChatMode, context: any AccountContextProtocol) -> ChatPresentationInterfaceState {
        let pinnedMsg = input.pinnedMessage
        let titlePeerView = input.titlePeerView
        let groupCallData = input.groupCallData
        let attachItems = input.attachItems
        let threadInfo = input.threadInfo
        let uiState = input.headerState
        let savedMessageTags = input.savedMessageTags
        let accountPeer = input.accountPeer
        let displaySavedChatsAsTopics = input.displaySavedChatsAsTopics
        let shortcuts = input.shortcuts
        let connectedBot = input.connectedBot
        let playedMessageEffects = input.playedMessageEffects
        let adMessages = input.adMessages
        let starsState = input.starsState
        let monoforumTopics = input.monoforumTopics
        let globalNotificationSettings = input.globalNotificationSettings
        if let peerView = peerView, let peer = peerView.peers[peerView.peerId], let mainPeer = peerViewMainPeer(peerView) {
            var present = presentation.updatedPeer { _ in
                return showsAsStranger ? hiddenChatsStrangerPeer(peer) : peer
            }.updatedMainPeer(showsAsStranger ? hiddenChatsStrangerPeer(mainPeer) : mainPeer)
                .withUpdatedAccountPeer(accountPeer)
                .withUpdatedStarsState(starsState)
            
            let discussionGroupId = linkedDiscussionGroupId(peer: mainPeer, cachedData: peerView.cachedData)

            if let peer = peer as? TelegramSecretChat {
                if let value = peer.messageAutoremoveTimeout {
                    present = present.withUpdatedMessageSecretTimeout(.known(.init(peerValue: value)))
                } else {
                    present = present.withUpdatedMessageSecretTimeout(.known(nil))
                }
            } else if let cachedData = peerView.cachedData as? CachedUserData {
                present = present.withUpdatedMessageSecretTimeout(showsAsStranger ? .known(nil) : cachedData.autoremoveTimeout)
            } else if let cachedData = peerView.cachedData as? CachedChannelData {
                present = present.withUpdatedMessageSecretTimeout(cachedData.autoremoveTimeout)
                    .withUpdatedAllowedReactions(cachedData.reactionSettings.knownValue?.allowedReactions)
            } else if let cachedData = peerView.cachedData as? CachedGroupData {
                present = present.withUpdatedMessageSecretTimeout(cachedData.autoremoveTimeout)
                    .withUpdatedAllowedReactions(cachedData.reactionSettings.knownValue?.allowedReactions)
            }
            
            var removePaidMessageFeeData: ChatPresentationInterfaceState.RemovePaidMessageFeeData?
            
            
            
            if let peer = peerViewMainPeer(titlePeerView) {
                if let threadInfo, !threadInfo.isMessageFeeRemoved, let channel = peerView.peers[peerView.peerId] as? TelegramChannel, let sendPaidMessageStars = channel.sendPaidMessageStars, channel.isMonoForum {
                    if let linkedMonoforumId = channel.linkedMonoforumId, let mainChannel = peerView.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.sendSomething) {
                        removePaidMessageFeeData = ChatPresentationInterfaceState.RemovePaidMessageFeeData(
                            peer: .init(peer),
                            amount: sendPaidMessageStars
                        )
                    }
                }
            }
            
            

            
            present = present.withUpdatedDiscussionGroupId(discussionGroupId)
            present = present.withUpdatedPinnedMessageId(pinnedMsg)
            present = present.withUpdatedAttachItems(attachItems)
            present = present.withUpdatedShortcuts(shortcuts)
            present = present.withUpdatedConnectedBot(connectedBot)
            present = present.withUpdatedPlayedMessageEffects(playedMessageEffects ?? [])
            let sidebarMode = peerId == context.peerId || (peer as? TelegramChannel)?.flags.contains(.isMonoforum) == true || (peer as? TelegramChannel)?.flags.contains(.displayForumAsSidebar) == true
            let currentMonoforumState: MonoforumUIState? = (peer as? TelegramUser)?.botInfo?.flags.contains(.displayForumAsSidebar) == true ? .vertical : uiState.monoforumState
            let monoforumState = ChatSidebarKind.resolvedMonoforumState(topicListAvailable: monoforumTopics != nil, currentState: currentMonoforumState, savedState: FastSettings.monoforumState(peerId), sidebarMode: sidebarMode)
            present = present.withUpdatedMonoforumState(monoforumState)
            present = present.withUpdatedRemovePaidMessageFeeData(removePaidMessageFeeData)

            let topics = (monoforumTopics ?? []).map {
                MonoforumItem(mode: .normal($0))
            }
            present = present.withUpdatedMonoforumTopics(topics)
            
            
            if peer.isBot {
                present = present.withUpdatedAdMessage(adMessages.fixed)
            }

            var contactStatus: ChatPeerStatus?
            if let cachedData = peerView.cachedData as? CachedUserData {
                contactStatus = ChatPeerStatus(canAddContact: !peerView.peerIsContact, peerStatusSettings: cachedData.peerStatusSettings)
            } else if let cachedData = peerView.cachedData as? CachedGroupData {
                contactStatus = ChatPeerStatus(canAddContact: false, peerStatusSettings: cachedData.peerStatusSettings)
            } else if let cachedData = peerView.cachedData as? CachedChannelData {
                contactStatus = ChatPeerStatus(canAddContact: false, peerStatusSettings: cachedData.peerStatusSettings)
            } else if let cachedData = peerView.cachedData as? CachedSecretChatData {
                contactStatus = ChatPeerStatus(canAddContact: !peerView.peerIsContact, peerStatusSettings: cachedData.peerStatusSettings)
            }
            
            var activeCall: CachedChannelData.ActiveCall? = nil
            var callJoinPeerId: PeerId? = nil
            var inviteRequestsPending: Int32? = nil
            var sendAsPeerId: PeerId? = nil
            var isNotAccessible: Bool = false
            switch mode {
            case .history, .thread, .customChatContents:
                if let cachedData = peerView.cachedData as? CachedChannelData {
                    if !mode.isThreadMode {
                        activeCall = cachedData.activeCall
                    }
                    callJoinPeerId = cachedData.callJoinPeerId
                    inviteRequestsPending = cachedData.inviteRequestsPending
                    sendAsPeerId = cachedData.sendAsPeerId
                    isNotAccessible = cachedData.isNotAccessible
                } else if let cachedData = peerView.cachedData as? CachedGroupData {
                    activeCall = cachedData.activeCall
                    callJoinPeerId = cachedData.callJoinPeerId
                    inviteRequestsPending = cachedData.inviteRequestsPending
                }
            default:
                break
            }
            
            if let cachedData = peerView.cachedData as? CachedUserData {
                present = present
                    .withUpdatedBlocked(cachedData.isBlocked)
                    .withUpdatedCanPinMessage(cachedData.canPinMessages || context.peerId == peerId)
                    .updateBotMenu { current in
                        if let botInfo = cachedData.botInfo {
                            var current = current ?? .init(commands: [], revealed: false, menuButton: botInfo.menuButton)
                            current.commands = botInfo.commands
                            current.menuButton = botInfo.menuButton
                            return current
                        }
                        return nil
                    }
            } else if let cachedData = peerView.cachedData as? CachedChannelData {
                if let peer = mainPeer as? TelegramChannel {
                    switch peer.info {
                    case let .group(info):
                        if info.flags.contains(.slowModeEnabled), peer.adminRights == nil && !peer.flags.contains(.isCreator), !canBypassChatRestrictions(cachedData) {
                            present = present.updateSlowMode({ value in
                                var value = value ?? SlowMode()
                                value = value.withUpdatedValidUntil(cachedData.slowModeValidUntilTimestamp)
                                if let timeout = cachedData.slowModeValidUntilTimestamp {
                                    if timeout > context.timestamp {
                                        value = value.withUpdatedTimeout(timeout - context.timestamp)
                                    } else {
                                        value = value.withUpdatedTimeout(nil)
                                    }
                                }
                                return value
                            })
                        } else {
                            present = present.updateSlowMode { _ in return nil }
                        }
                    default:
                        present = present.updateSlowMode { _ in return nil }
                    }
                }
            }
            
            if let notificationSettings = peerView.notificationSettings as? TelegramPeerNotificationSettings {
                present = present.updatedNotificationSettings(notificationSettings, mutedByDefault: !globalNotificationSettings.postboxAccessor.defaultIncludePeer(peer))
            }
            present = present.withUpdatedPeerStatusSettings(contactStatus)
            present = present.withUpdatedInviteRequestsPending(inviteRequestsPending)
            present = present.withUpdatedCurrentSendAsPeerId(sendAsPeerId)
            present = present.withUpdatedIsNotAccessible(isNotAccessible)
            present = present.withUpdatedSavedMessageTags(.init(tags: savedMessageTags.0, files: savedMessageTags.1))
            present = present.withUpdatedDisplaySavedChatsAsTopics(displaySavedChatsAsTopics)
            
            present = present.updatedGroupCall { current in
                if let call = activeCall {
                    return ChatActiveGroupCallInfo(activeCall: call, data: groupCallData, callJoinPeerId: callJoinPeerId, joinHash: current?.joinHash, isLive: peer.isGigagroup || peer.isChannel)
                } else {
                    return nil
                }
            }
            
            if let contents = mode.customChatContents as? HTMLDemoChatContents {
                present = present.updateBotMenu { current in
                    return ChatPresentationInterfaceState.BotMenu(commands: contents.botCommands, revealed: current?.revealed ?? false, menuButton: .commands)
                }
            }
            
            present = present.withUpdatedCachedData(peerView.cachedData)
            return present.withUpdatedThreadInfo(threadInfo)
                .withUpdatedPresence(peerView.peerPresences[peerView.peerId] as? TelegramUserPresence)
        }
        return presentation
    }
}
