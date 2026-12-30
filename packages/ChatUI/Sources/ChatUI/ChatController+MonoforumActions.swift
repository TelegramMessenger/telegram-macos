import ChatCore
import ChatHistoryModel
import TelegramCore
import SwiftSignalKit
import InAppSettings
import InputDataUI
import LoomTelegram
import TelegramContext
import TelegramEngineBackend

private struct TopicMenu: LoomEncodableRecord {
    let hasForum, managed, item, topic, user, owner, manageTopics, deleteMessages, general, unread: Bool
    let paid, feeRemoved, current, pinned, canPin, muted, closed: Bool
}

extension ChatController {
    func openTopic(_ threadId: Int64?, carriesComposer: Bool = false) {
        cancel(.topic)
        cancelMessageFocus()
        guard chatLocation.threadId != threadId else { return scrollup() }
        let context = self.context, peerId = chatInteraction.peerId, isMonoforum = chatInteraction.isMonoforum
        let composer: Signal<OpaqueChatInterfaceState?, NoError> = carriesComposer ? .single(nil) : context.engine.peers.getOpaqueChatInterfaceState(peerId: peerId, threadId: threadId)
        let location: Signal<ChatLocation, FetchChannelReplyThreadMessageError>
        if let threadId, !isMonoforum, threadId != EngineMessage.newTopicThreadId {
            let id = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: threadId))
            location = context.engine.messages.fetchChannelReplyThreadMessage(messageId: id, atMessageId: nil) |> map { .thread($0) }
        } else {
            location = .single(threadId.map { .makeSaved(peerId, threadId: $0, isMonoforum: isMonoforum) } ?? .peer(peerId))
        }
        run(.topic, (combineLatest(location, composer |> castError(FetchChannelReplyThreadMessageError.self)) |> deliverOnMainQueue).start(next: { [weak self] location, stored in
            guard let self, carriesComposer || self.page?.asksBeforeLeaving(isReplaced: false, then: { [weak self] in self?.openTopic(threadId) }) != true else { return }
            if !carriesComposer { self.chatInteraction.saveState(true, detached: true) }
            let stored = ChatInterfaceState.parse(stored, in: self.chatInteraction.storesDraft ? .init(account: context.peerId, location: location, mode: self.mode) : nil, of: context.engine)
            self.readMark = .init()
            _ = self.chatLocationContextHolder.swap(nil)
            self.chatInteraction.update { present in
                let present = present.withUpdatedChatLocation(location).updatedInterfaceState { composerAfterTopicSwitch(current: $0, stored: stored, carriesComposer: carriesComposer) }
                return carriesComposer ? present : present.withoutSelectionState()
            }
            self.chatInteraction.didLoadDraft(carriesComposer ? nil : self.chatInteraction.presentation.interfaceState)
        }))
    }

    func followNewTopics() {
        show(context.account.pendingMessageManager.newTopicEvents(peerId: chatLocation.peerId)) { chat, event in
            guard case .didMove(EngineMessage.newTopicThreadId, let threadId) = event, [nil, EngineMessage.newTopicThreadId].contains(chat.chatLocation.threadId) else { return }
            chat.openTopic(threadId, carriesComposer: true)
        }
    }

    func installMonoforumActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: EnginePeer.Id = self.chatInteraction.peerId
        chatInteraction.updateChatLocationThread = { [weak self] in self?.openTopic($0) }
        chatInteraction.openMonoforum = { [weak self] peerId in
            let peer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue
            _ = peer.startStandalone(next: { [weak self] peer in
                guard let peer, let self else { return }
                self.chatInteraction.saveState(scrollState: self.immediateScrollState())
                let location: ChatLocation = peer._asPeer().groupAccess.canManageDirect ? .makeSaved(peerId, peerId: context.peerId, isMonoforum: true) : .peer(peerId)
                if let navigation = self.navigationController { LoomScreens.open("chat.screen", context: context, native: ["location": location], presentation: .push, navigation: navigation) }
            })
        }

        chatInteraction.toggleMonoforumState = { [weak self] in
            guard let self else {
                return
            }
            guard (self.chatInteraction.peer as? TelegramUser)?.botInfo?.flags.contains(.displayForumAsSidebar) != true else {
                return
            }
            let layout: MonoforumUIState = self.uiState.header.topicLayout == .vertical ? .horizontal : .vertical
            AccountPreferences(context.account.id.int64).setMonoforumState(peerId, state: layout)
            self.mutateState { $0.header.savedTopicLayout = layout }
        }

        chatInteraction.monoforumMenuItems = { [weak chatInteraction] item in
            guard let chatInteraction, let peer = chatInteraction.peer, peer.isForumOrMonoForum else { return [] }
            let flags = (peer as? TelegramUser)?.botInfo?.flags
            let thread = item?.threadData
            let user = item?.renderedPeer.chatOrMonoforumMainPeer
            let facts = TopicMenu(
                hasForum: flags?.contains(.hasForum) == true, managed: flags?.contains(.forumManagedByUser) == true,
                item: item != nil, topic: thread != nil, user: user != nil, owner: thread?.isOwnedByMe == true,
                manageTopics: (peer as? TelegramChannel)?.hasPermission(.manageTopics) == true, deleteMessages: (peer as? TelegramChannel)?.hasPermission(.deleteAllMessages) == true, general: item.map(ChatHeaderState.MonoforumData.threadId) == 1, unread: item?.readCounters?.isUnread == true, paid: chargedPrice(peer.sendPaidMessageStars) != nil,
                feeRemoved: chatInteraction.presentation.removePaidMessageFeeData != nil, current: user?.id.toInt64() == chatInteraction.chatLocation.threadId,
                pinned: item?.chatListIndex.pinningIndex != nil, canPin: (peer as? TelegramChannel)?.hasPermission(.manageTopics) ?? peer.isBot,
                muted: item?.isMuted == true, closed: thread?.isClosed == true
            )
            return LoomMenuHost.items("chat.actions.menu", bundle: .module, data: facts.loomValue, handler: "topicMenu") { [weak chatInteraction] action in
                if action.text == "new" {
                    chatInteraction?.updateChatLocationThread(EngineMessage.newTopicThreadId)
                    return
                }
                guard let item else { return }
                let id = ChatHeaderState.MonoforumData.threadId(item)
                switch action.text {
                case "edit":
                    if let thread { context.openEditForumTopic(peer.id, data: thread, threadId: id) }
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
                    _ = PeerMuteRules.toggle(context.engine, peerId: peerId, threadId: id).startStandalone()
                case "close":
                    if let thread { context.sayIfRefused(context.engine.peers.setForumChannelTopicClosed(id: peerId, threadId: id, isClosed: !thread.isClosed)) }
                case "delete":
                    _ = ChatCore.removeChatInteractively(context: context, peerId: peerId, threadId: id, offerDeleteForAll: true).startStandalone()
                default: break
                }
            }
        }
    }
}
