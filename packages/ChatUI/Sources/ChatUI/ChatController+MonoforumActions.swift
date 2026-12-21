import LoomAppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import InputDataUI
import LoomTelegram
import TelegramContext

private struct TopicMenu: LoomEncodableRecord {
    let hasForum, managed, item, topic, user, owner, admin, unread: Bool
    let paid, feeRemoved, current, pinned, canPin, muted, closed: Bool
}

extension ChatController {
    func installMonoforumActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        chatInteraction.openMonoforum = { [weak self] peerId in
            guard let self else {
                return
            }
            
            let peer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue
            
            _ = peer.startStandalone(next: { [weak self] peer in
                
                guard let peer, let self else {
                    return
                }
                self.chatInteraction.saveState(scrollState: self.immediateScrollState())
                
                let location: ChatLocation = peer._asPeer().groupAccess.canManageDirect ? .makeSaved(peerId, peerId: context.peerId, isMonoforum: true) : .peer(peerId)
                self.navigationController?.push(ChatController.makePage(context: context, chatLocation: location, mode: .history))

            })
        }

        chatInteraction.editPostSuggestion = { [weak chatInteraction] data in
            if let chatInteraction { openEditPostSuggestion(chatInteraction, data) }
        }

        chatInteraction.toggleMonoforumState = { [weak self] in
            guard let self else {
                return
            }
            guard (self.chatInteraction.peer as? TelegramUser)?.botInfo?.flags.contains(.displayForumAsSidebar) != true else {
                return
            }
            self.mutateState { current in
                current.monoforumState = current.monoforumState == .vertical ? .horizontal : .vertical
            }
            FastSettings.setMonoforumState(peerId, state: self.uiState.with { $0.monoforumState ?? .vertical })
        }

        chatInteraction.monoforumMenuItems = { [weak chatInteraction] item in
            guard let chatInteraction, let peer = chatInteraction.peer, peer.isForumOrMonoForum else { return [] }
            let flags = (peer as? TelegramUser)?.botInfo?.flags
            let thread = item?.threadData
            let user = item?.renderedPeer.chatOrMonoforumMainPeer
            let facts = TopicMenu(
                hasForum: flags?.contains(.hasForum) == true, managed: flags?.contains(.forumManagedByUser) == true,
                item: item != nil, topic: thread != nil, user: user != nil, owner: thread?.isOwnedByMe == true,
                admin: peer.isAdmin, unread: item?.readCounters?.isUnread == true, paid: peer.sendPaidMessageStars != nil,
                feeRemoved: chatInteraction.presentation.removePaidMessageFeeData != nil, current: user?.id.toInt64() == chatInteraction.chatLocation.threadId,
                pinned: item?.chatListIndex.pinningIndex != nil, canPin: (peer as? TelegramChannel)?.hasPermission(.pinMessages) ?? peer.isBot,
                muted: item?.isMuted == true, closed: thread?.isClosed == true
            )
            return LoomMenuHost.items("chat.actions.menu", bundle: .module, data: facts.loomValue, handler: "topicMenu") { [weak chatInteraction] action in
                if action.text == "new" {
                    chatInteraction?.updateChatLocationThread(Message.newTopicThreadId)
                    return
                }
                guard let item else { return }
                let id = ChatHeaderState.MonoforumData.threadId(item)
                switch action.text {
                case "edit":
                    if let thread { ChatUIHooks.shared.editForumTopic(peer.id, thread, id, context) }
                case "read":
                    if thread != nil {
                        _ = context.engine.messages.markForumThreadAsRead(peerId: peerId, threadId: id).start()
                    } else {
                        _ = context.engine.messages.togglePeerUnreadMarkInteractively(peerId: peerId, threadId: id, setToValue: true).startStandalone()
                    }
                case "fee":
                    if let user { _ = context.engine.peers.reinstateNoPaidMessagesException(scopePeerId: peer.id, peerId: user.id).startStandalone() }
                case "pin":
                    let signal = context.engine.peers.toggleForumChannelTopicPinned(id: peerId, threadId: id) |> deliverOnMainQueue
                    _ = signal.startStandalone(error: { error in
                        if case let .limitReached(count) = error {
                            LoomAppUI.info(L.chatList.contextPinErrorTopics(count), for: context.window)
                        } else if thread != nil {
                            LoomAppUI.info(L.unscoped.unknownError, for: context.window)
                        }
                    })
                case "mute":
                    if item.isMuted, thread?.notificationSettings.muteState == .default {
                        _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: id, muteInterval: 0).startStandalone()
                    } else {
                        _ = context.engine.peers.togglePeerMuted(peerId: peerId, threadId: id).startStandalone()
                    }
                case "close":
                    if let thread { _ = context.engine.peers.setForumChannelTopicClosed(id: peerId, threadId: id, isClosed: !thread.isClosed).startStandalone() }
                case "delete":
                    _ = ChatUIHooks.shared.removeChatInteractively(context, peerId, id, nil).startStandalone()
                default: break
                }
            }
        }
    }
}
