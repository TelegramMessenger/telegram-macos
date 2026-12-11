import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import AlertsUI
import InputDataUI
import LocalAnimations
import TelegramContext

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
                
                if peer._asPeer().groupAccess.canManageDirect {
                    let location: ChatLocation = .makeSaved(peerId, peerId: context.peerId, isMonoforum: true)
                    
                    self.navigationController?.push(ChatAdditionController(context: context, chatLocation: location, mode: .history))

                } else {
                    self.navigationController?.push(ChatAdditionController(context: context, chatLocation: .peer(peerId), mode: .history))
                }

            })
        }

        chatInteraction.editPostSuggestion = { [weak self] data in
            if let chatInteraction = self?.chatInteraction {
                LoomScreens.open(
                    "chat.edit_post_suggestion",
                    context: chatInteraction.context,
                    state: EditPostSuggestionLoomLibrary.state(context: chatInteraction.context, data: data),
                    native: ["peerId": chatInteraction.peerId],
                    presentation: .modal,
                    onResult: { [weak chatInteraction] result in
                        EditPostSuggestionLoomLibrary.apply(result, mode: data.mode, to: chatInteraction)
                    }
                )
            }
        }

        chatInteraction.toggleMonoforumState = { [weak self] in
            guard let self else {
                return
            }
            guard (self.chatInteraction.peer as? TelegramUser)?.botInfo?.flags.contains(.displayForumAsSidebar) != true else {
                return
            }
            self.updateState { current in
                var current = current
                current.monoforumState = current.monoforumState == .vertical ? .horizontal : .vertical
                return current
            }
            FastSettings.setMonoforumState(peerId, state: self.uiState.with { $0.monoforumState ?? .vertical })
        }

        chatInteraction.monoforumMenuItems = { [weak self] item in
            var items: [ContextMenuItem] = []

            let threadId = item.uniqueId

            guard let peer = self?.chatInteraction.peer, peer.isForumOrMonoForum else {
                return .single([])
            }

            if let user = peer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum), botInfo.flags.contains(.forumManagedByUser) {
                items.append(ContextMenuItem(L.chatMonoforum.newChat, handler: { [weak self] in
                    self?.chatInteraction.updateChatLocationThread(Message.newTopicThreadId)
                }, itemImage: MenuAnimation.menu_create_group.value))
                if item.item != nil {
                    items.append(ContextSeparatorItem())
                }
            }

            if let item = item.item, let threadData = item.threadData {
                
                if threadData.isOwnedByMe || peer.isAdmin {
                    items.append(ContextMenuItem(L.navigation.edit, handler: {
                        ChatUIHooks.shared.editForumTopic(peer.id, threadData, threadId, context)
                    }, itemImage: MenuAnimation.menu_edit.value))
                }
                
                if let readCounters = item.readCounters, readCounters.isUnread {
                    items.append(ContextMenuItem(L.chatList.contextMaskAsRead, handler: {
                        _ = context.engine.messages.markForumThreadAsRead(peerId: peerId, threadId: threadId).start()
                    }, itemImage: MenuAnimation.menu_read.value))
                }
                
                let isPinned = item.chatListIndex.pinningIndex != nil
                let isMuted = item.isMuted
                let isClosedTopic = threadData.isClosed
                
                let canPin = (peer as? TelegramChannel)?.hasPermission(.pinMessages) ?? peer.isBot
                
                if canPin {
                    items.append(ContextMenuItem(!isPinned ? L.chatList.contextPin : L.chatList.contextUnpin, handler: {
                        let signal = context.engine.peers.toggleForumChannelTopicPinned(id: peerId, threadId: threadId) |> deliverOnMainQueue
                        
                        _ = signal.startStandalone(error: { error in
                            switch error {
                            case let .limitReached(count):
                                alert(for: context.window, info: L.chatList.contextPinErrorTopics(count))
                            default:
                                alert(for: context.window, info: L.unscoped.unknownError)
                            }
                        })
                    }, itemImage: !isPinned ? MenuAnimation.menu_pin.value : MenuAnimation.menu_unpin.value))
                }
                
                items.append(ContextMenuItem(isMuted ? L.chatList.contextUnmute : L.chatList.contextMute, handler: {
                    if isMuted, threadData.notificationSettings.muteState == .default {
                        _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: 0).startStandalone()
                    } else {
                        _ = context.engine.peers.togglePeerMuted(peerId: peerId, threadId: threadId).startStandalone()
                    }
                }, itemImage: isMuted ? MenuAnimation.menu_unmuted.value : MenuAnimation.menu_mute.value))
        
                
                if threadData.isOwnedByMe || peer.isAdmin {
                    items.append(ContextMenuItem(!isClosedTopic ? L.chatList.contextPause : L.chatList.contextStart, handler: {
                        _ = context.engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: !isClosedTopic).startStandalone()
                    }, itemImage: !isClosedTopic ? MenuAnimation.menu_pause.value : MenuAnimation.menu_play.value))
                    
                    items.append(ContextSeparatorItem())
                    items.append(ContextMenuItem(L.chatList.contextDelete, handler: {
                        _ = ChatUIHooks.shared.removeThreadInteractively(context, peerId, threadId, nil).startStandalone()
                    }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
                }
            } else if let item = item.item, let user = item.renderedPeer.chatOrMonoforumMainPeer {
                if let readCounters = item.readCounters, readCounters.isUnread {
                    items.append(ContextMenuItem(L.chatList.contextMaskAsRead, handler: {
                        _ = context.engine.messages.togglePeerUnreadMarkInteractively(peerId: peerId, threadId: threadId, setToValue: true).startStandalone()
                    }, itemImage: MenuAnimation.menu_read.value))
                }
                
                let isPinned = item.chatListIndex.pinningIndex != nil
                let isMuted = item.isMuted
                
                if let _ = peer.sendPaidMessageStars, self?.chatInteraction.presentation.removePaidMessageFeeData == nil, user.id.toInt64() == self?.chatInteraction.chatLocation.threadId {
                    items.append(ContextMenuItem(L.chat.contextReturnMessageFee, handler: {
                        _ = context.engine.peers.reinstateNoPaidMessagesException(scopePeerId: peer.id, peerId: user.id).startStandalone()
                    }, itemImage: MenuAnimation.menu_plus.value))
                }
                
                items.append(ContextMenuItem(!isPinned ? L.chatList.contextPin : L.chatList.contextUnpin, handler: {
                    let signal = context.engine.peers.toggleForumChannelTopicPinned(id: peerId, threadId: threadId) |> deliverOnMainQueue
                    
                    _ = signal.startStandalone(error: { error in
                        switch error {
                        case let .limitReached(count):
                            alert(for: context.window, info: L.chatList.contextPinErrorTopics(count))
                        default:
                            break
//                            alert(for: context.window, info: strings().unknownError)
                        }
                    })
                }, itemImage: !isPinned ? MenuAnimation.menu_pin.value : MenuAnimation.menu_unpin.value))
                
               
                
                items.append(ContextMenuItem(isMuted ? L.chatList.contextUnmute : L.chatList.contextMute, handler: {
                    if isMuted, item.threadData?.notificationSettings.muteState == .default {
                        _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: 0).startStandalone()
                    } else {
                        _ = context.engine.peers.togglePeerMuted(peerId: peerId, threadId: threadId).startStandalone()
                    }
                }, itemImage: isMuted ? MenuAnimation.menu_unmuted.value : MenuAnimation.menu_mute.value))
        
                items.append(ContextSeparatorItem())
                items.append(ContextMenuItem(L.chatList.contextDelete, handler: {
                    _ = ChatUIHooks.shared.removeThreadInteractively(context, peerId, threadId, nil).startStandalone()
                }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))

            }
                        
            return .single(items)
        }
    }
}
