import InputDataUI
import LoomAppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext

extension ChatController {
    func installPinnedActions(chatLocation: @escaping ()->ChatLocation) {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        chatInteraction.focusPinnedMessageId = { [weak self] messageId in
            if let self, self.mode.customChatContents != nil {
                self.customPinnedIndex.set(self.customPinnedIndexValue.modify { $0 + 1 })
            }
            self?.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterActionEmpty { [weak self] in
                self?.chatInteraction.update({$0.withUpdatedTempPinnedMaxId(messageId)})
            })
        }

        chatInteraction.updatePinned = { [weak self] pinnedId, dismiss, silent, forThisPeerOnlyIfPossible in
            if let `self` = self {
                let pinnedUpdate: PinnedMessageUpdate = dismiss ? .clear(id: pinnedId) : .pin(id: pinnedId, silent: silent, forThisPeerOnlyIfPossible: forThisPeerOnlyIfPossible)
                let peerId = self.chatInteraction.peerId
                let update = context.engine.messages.requestUpdatePinnedMessage(peerId: peerId, update: pinnedUpdate) |> `catch` { _ in Signal<Void, NoError>.complete() }
                guard let request = self.chatInteraction.messageWait(update, on: pinnedId) else { return }
                if let peer = self.chatInteraction.peer as? TelegramChannel {
                    if peer.hasPermission(.pinMessages) || (peer.isChannel && peer.hasPermission(.editAllMessages)) {
                        
                        let verify = dismiss ? chatAsk(L.chat.confirmUnpin, title: L.chat.confirmUnpinHeader, ok: L.chat.confirmUnpinOK, for: context.window) |> map { $0.ok } |> filter { $0 } : .single(true)
                        
                        self.updatePinnedDisposable.set((verify |> mapToSignal { _ in request }).start(), forKey: pinnedId)
                    } else {
                        self.chatInteraction.update({$0.updatedInterfaceState({$0.withAddedDismissedPinnedIds([pinnedId])})})
                    }
                } else if self.chatInteraction.peerId.namespace == Namespaces.Peer.CloudUser
                            || (self.chatInteraction.peer as? TelegramGroup)?.canPinMessage == true {
                    if dismiss {
                        LoomAppUI.ask(L.chat.confirmUnpin, title: L.chat.confirmUnpinHeader, ok: L.chat.confirmUnpinOK, for: context.window) { [weak self] answer in
                            guard answer.ok else { return }
                            self?.updatePinnedDisposable.set(request.start(), forKey: pinnedId)
                        }
                    } else {
                        self.updatePinnedDisposable.set(request.start(), forKey: pinnedId)
                    }
                }
            }
        }

        chatInteraction.openPinnedMessages = { [weak self, unowned context] messageId in
            guard let `self` = self else {
                return
            }
            let controller = ChatController.makePage(context: context, chatLocation: chatLocation(), mode: .pinned, focusTarget: .init(messageId: messageId))
            ChatController.binding(controller)?.chatInteraction.pinnedMessagesOpener = self
            self.navigationController?.push(controller)
        }

        chatInteraction.unpinAllMessages = { [weak self, unowned context] in
            guard let `self` = self else {
                return
            }
            
            guard let peer = self.chatInteraction.presentation.peer else {
                return
            }
            
            var canManagePin = false
            if let channel = peer as? TelegramChannel {
                canManagePin = channel.hasPermission(.pinMessages)
            } else if let group = peer as? TelegramGroup {
                switch group.role {
                case .creator, .admin:
                    canManagePin = true
                default:
                    if let defaultBannedRights = group.defaultBannedRights {
                        canManagePin = !defaultBannedRights.flags.contains(.banPinMessages)
                    } else {
                        canManagePin = true
                    }
                }
            } else if let _ = peer as? TelegramUser, self.chatInteraction.presentation.canPinMessage {
                canManagePin = true
            }

            if canManagePin {
                let count = self.chatInteraction.presentation.pinnedMessageId?.totalCount ?? 1
                
                LoomAppUI.ask(L.chat.unpinAllMessagesConfirmation(count), ok: L.chat.confirmUnpinOK, cancel: L.modal.cancel, for: context.window) { [weak self] answer in
                    guard answer.ok else { return }
                    let _ = (context.engine.messages.requestUnpinAllMessages(peerId: peerId, threadId: self?.chatLocation.threadId)
                        |> deliverOnMainQueue).start(error: { _ in
                            
                        }, completed: { [weak self] in
                            self?.navigationController?.back()
                        })
                }
            } else {
                self.chatInteraction.update({ state in
                    return state.updatedInterfaceState { $0.withAddedDismissedPinnedIds(state.pinnedMessageId?.others.map { $0 } ?? [] )}
                })
                self.navigationController?.back()
            }

            
            
        }
    }
}
