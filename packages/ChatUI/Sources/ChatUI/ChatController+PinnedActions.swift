import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import AlertsUI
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
            self?.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterActionEmpty { [weak self] _ in
                self?.chatInteraction.update({$0.withUpdatedTempPinnedMaxId(messageId)})
            })
        }

        chatInteraction.updatePinned = { [weak self] pinnedId, dismiss, silent, forThisPeerOnlyIfPossible in
            if let `self` = self {
                
                let pinnedUpdate: PinnedMessageUpdate = dismiss ? .clear(id: pinnedId) : .pin(id: pinnedId, silent: silent, forThisPeerOnlyIfPossible: forThisPeerOnlyIfPossible)
                let peerId = self.chatInteraction.peerId
                if let peer = self.chatInteraction.peer as? TelegramChannel {
                    if peer.hasPermission(.pinMessages) || (peer.isChannel && peer.hasPermission(.editAllMessages)) {
                        
                        let verify = dismiss ? verifyAlertSignal(for: context.window, header: L.chat.confirmUnpinHeader, information: L.chat.confirmUnpin, ok: L.chat.confirmUnpinOK) |> map { $0 == .basic } |> filter { $0 } : .single(true)
                        
                        self.updatePinnedDisposable.set((verify |> mapToSignal { _ in return
                            showModalProgress(signal: context.engine.messages.requestUpdatePinnedMessage(peerId: peerId, update: pinnedUpdate) |> `catch` { _ in .complete() }, for: context.window)}).start())
                    } else {
                        self.chatInteraction.update({$0.updatedInterfaceState({$0.withAddedDismissedPinnedIds([pinnedId])})})
                    }
                } else if self.chatInteraction.peerId.namespace == Namespaces.Peer.CloudUser {
                    if dismiss {
                        verifyAlert_button(for: context.window, header: L.chat.confirmUnpinHeader, information: L.chat.confirmUnpin, ok: L.chat.confirmUnpinOK, successHandler: { [weak self] _ in
                            self?.updatePinnedDisposable.set(showModalProgress(signal: context.engine.messages.requestUpdatePinnedMessage(peerId: peerId, update: pinnedUpdate), for: context.window).start())
                        })
                    } else {
                        self.updatePinnedDisposable.set(showModalProgress(signal: context.engine.messages.requestUpdatePinnedMessage(peerId: peerId, update: pinnedUpdate), for: context.window).start())
                    }
                } else if let peer = self.chatInteraction.peer as? TelegramGroup, peer.canPinMessage {
                    if dismiss {
                        verifyAlert_button(for: context.window, header: L.chat.confirmUnpinHeader, information: L.chat.confirmUnpin, ok: L.chat.confirmUnpinOK, successHandler: {  [weak self]_ in
                            self?.updatePinnedDisposable.set(showModalProgress(signal: context.engine.messages.requestUpdatePinnedMessage(peerId: peerId, update: pinnedUpdate), for: context.window).start())
                        })
                    } else {
                        self.updatePinnedDisposable.set(showModalProgress(signal: context.engine.messages.requestUpdatePinnedMessage(peerId: peerId, update: pinnedUpdate), for: context.window).start())
                    }
                }
            }
        }

        chatInteraction.openPinnedMessages = { [weak self, unowned context] messageId in
            guard let `self` = self else {
                return
            }
            let controller = ChatAdditionController(context: context, chatLocation: chatLocation(), mode: .pinned, focusTarget: .init(messageId: messageId))
            controller.chatInteraction.pinnedMessagesOpener = self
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
                
                verifyAlert_button(for: context.window, information: L.chat.unpinAllMessagesConfirmation(count), ok: L.chat.confirmUnpinOK, cancel: L.modal.cancel, successHandler: { [weak self] _ in
                    let _ = (context.engine.messages.requestUnpinAllMessages(peerId: peerId, threadId: self?.chatLocation.threadId)
                        |> deliverOnMainQueue).start(error: { _ in
                            
                        }, completed: { [weak self] in
                            self?.navigationController?.back()
                        })
                })
            } else {
                self.chatInteraction.update({ state in
                    return state.updatedInterfaceState { $0.withAddedDismissedPinnedIds(state.pinnedMessageId?.others.map { $0 } ?? [] )}
                })
                self.navigationController?.back()
            }

            
            
        }
    }
}
