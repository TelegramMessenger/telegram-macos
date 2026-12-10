import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import AlertsUI
import LockdownDialogs
import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramTheme

extension ChatController {
    func installPeerSafetyActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        chatInteraction.addContact = { [weak self] in
            if let peerId = self?.chatInteraction.presentation.mainPeer?.id {
                LoomScreens.open("chat.newcontact", context: context, state: ["peerId": .string(String(peerId.toInt64()))], presentation: .modal)
            }
        }

        chatInteraction.blockContact = { [weak self] in
            if let chatInteraction = self?.chatInteraction, let peer = chatInteraction.presentation.mainPeer {
                if peer.isUser || peer.isBot {
                    if peer.isBot, chatInteraction.presentation.peerStatus?.peerStatusSettings?.botInviterId != nil {
                        self?.reportPeerDisposable.set((verifyAlertSignal(for: context.window, header: L.chat.controllerBlockBot, information: L.blockContact.title(peer.compactDisplayTitle), ok: L.chat.controllerBlockBot, cancel: L.modal.cancel)
                        |> filter { $0 == .basic }
                        |> mapToSignal { _ -> Signal<Never, NoError> in
                            return context.blockedPeersContext.add(peerId: peer.id) |> `catch` { _ in .complete() }
                        }).start())
                        return
                    }
                    let options: [ModalOptionSet] = [ModalOptionSet(title: L.blockContact.optionsReport, selected: true, editable: true), ModalOptionSet(title: L.blockContact.optionsDeleteChat, selected: true, editable: true)]
                    
                    showModal(with: ModalOptionSetController(context: chatInteraction.interactionContext, options: options, actionText: (L.blockContact.optionsAction(peer.compactDisplayTitle), theme.colors.redUI), desc: L.blockContact.title(peer.compactDisplayTitle), title: L.blockContact.optionsTitle, result: { result in
                        let perform = {
                            var signals:[Signal<Never, NoError>] = []
                        
                        
                            signals.append(context.blockedPeersContext.add(peerId: peer.id) |> `catch` { _ in return .complete() })
                        
                            if result[1] == .selected {
                                signals.append(context.engine.peers.removePeerChat(peerId: chatInteraction.peerId, reportChatSpam: result[0] == .selected) |> ignoreValues)
                            } else if result[0] == .selected {
                            
                                signals.append(context.engine.peers.reportPeer(peerId: peer.id) |> ignoreValues)
                            }
                            let closeChat = result[1] == .selected
                        
                            _ = showModalProgress(signal: combineLatest(signals), for: context.window).start(completed: {
                                if closeChat {
                                    context.bindings.rootNavigation().back()
                                }
                            })
                        }
                        if result[1] == .selected {
                            confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: L.confirm.delete, information: peer.compactDisplayTitle, action: L.confirm.delete) { confirmed in
                                if confirmed { perform() }
                            }
                        } else {
                            perform()
                        }
                    }), for: context.window)
                } else {
                    chatInteraction.reportSpamAndClose()
                }
               
            }
            
        }

        chatInteraction.unarchive = { [weak self] in
            _ = context.engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .root).start()
            let removeFlagsSignal = context.account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [peerId], update: { peerId, cachedData in
                    if let cachedData = cachedData as? CachedUserData {
                        var settings = cachedData.peerStatusSettings ?? PeerStatusSettings()
                        settings.flags.subtract([.autoArchived, .canBlock, .canReport])
                        return cachedData.withUpdatedPeerStatusSettings(settings)
                    }
                    if let cachedData = cachedData as? CachedChannelData {
                        let current = cachedData.peerStatusSettings
                        var flags = current?.flags ?? []
                        flags.remove(.autoArchived)
                        flags.remove(.canBlock)
                        flags.remove(.canReport)
                        return cachedData.withUpdatedPeerStatusSettings(PeerStatusSettings(flags: flags, managingBot: nil))
                    }
                    if let cachedData = cachedData as? CachedGroupData {
                        let current = cachedData.peerStatusSettings
                        var flags = current?.flags ?? []
                        flags.remove(.autoArchived)
                        flags.remove(.canBlock)
                        flags.remove(.canReport)
                        return cachedData.withUpdatedPeerStatusSettings(PeerStatusSettings(flags: flags, managingBot: nil))
                    }
                    return cachedData
                })
            }
            let unmuteSignal = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: self?.chatLocation.threadId, muteInterval: nil)
            
            _ = combineLatest(unmuteSignal, removeFlagsSignal).start()
        }

        chatInteraction.boostToUnrestrict = { source in
            let signal: Signal<(Peer, ChannelBoostStatus?, MyBoostStatus?)?, NoError> = context.account.postbox.loadedPeerWithId(peerId) |> mapToSignal { value in
                return combineLatest(context.engine.peers.getChannelBoostStatus(peerId: value.id), context.engine.peers.getMyBoostStatus()) |> map {
                    (value, $0, $1)
                }
            }
            _ = showModalProgress(signal: signal, for: context.window).start(next: { value in
                if let value = value, let boosts = value.1 {
                    if let controller = AppActions.perform(.featureMakeBoostChannelModal, context, (value.0, boosts, value.2, source)) ?? nil {
                        showModal(with: controller, for: context.window)
                    }
                } else {
                    alert(for: context.window, info: L.unscoped.unknownError)
                }
            })
        }

        chatInteraction.unblock = { [weak self] in
            if let strongSelf = self {
                let presentation = strongSelf.chatInteraction.presentation
                if let peer = presentation.mainPeer {
                    strongSelf.unblockDisposable.set(context.blockedPeersContext.remove(peerId: peer.id).start())
                }
            }
        }

        chatInteraction.reportBotInvitationSpam = { [weak self] in
            self?.reportPeerDisposable.set((verifyAlertSignal(for: context.window, header: L.chat.confirmReportSpamHeader, information: L.chat.controllerReportThePersonWhoInvitedYouToThisBot, ok: L.message.contextReport, cancel: L.modal.cancel)
            |> filter { $0 == .basic }
            |> mapToSignal { _ in
                return showModalProgress(signal: context.engine.peers.reportBotInvitationSpam(botPeerId: peerId), for: context.window)
            }).start(next: { accepted in
                showModalText(for: context.window, text: accepted ? L.chat.controllerInvitationReported : L.unscoped.unknownError)
            }))
        }

        chatInteraction.reportSpamAndClose = { [weak self] in
            let title: String
            if let peer = self?.chatInteraction.peer {
                if peer.isUser {
                    title = L.chat.confirmReportSpamUser
                } else if peer.isChannel {
                    title = L.chat.confirmReportSpamChannel
                } else if peer.isGroup || peer.isSupergroup {
                    title = L.chat.confirmReportSpamGroup
                } else {
                    title = L.chat.confirmReportSpam
                }
            } else {
                title = L.chat.confirmReportSpam
            }
            
            self?.reportPeerDisposable.set((verifyAlertSignal(for: context.window, header: L.chat.confirmReportSpamHeader, information: title, ok: L.message.contextReport, cancel: L.modal.cancel) |> filter { $0 == .basic }
            |> mapToSignal { _ in
                return confirmLockdownDestructiveActionSignal(for: context.window, scope: .extended, title: L.chat.confirmReportSpamHeader, information: title, action: L.message.contextReport)
            }
            |> filter { $0 }
            |> mapToSignal { [weak self] _ in
                return context.engine.peers.reportPeer(peerId: peerId) |> deliverOnMainQueue |> mapToSignal { [weak self] _ -> Signal<Void, NoError> in
                    if let peer = self?.chatInteraction.peer {
                        if peer.id.namespace == Namespaces.Peer.CloudUser {
                            return context.engine.peers.removePeerChat(peerId: peerId, reportChatSpam: true) |> deliverOnMainQueue
                                |> mapToSignal { _ in
                                    return Signal<Void, NoError> { subscriber in
                                        return context.blockedPeersContext.add(peerId: peer.id).start(error: { _ in
                                            subscriber.putCompletion()
                                        }, completed: {
                                            subscriber.putCompletion()
                                        })
                                    }
                            }
                        } else {
                            return context.engine.peers.removePeerChat(peerId: peerId, reportChatSpam: true)
                        }
                    }
                    return .complete()
                    }
                    |> deliverOnMainQueue
                }).start(next: { [weak self] in
                    self?.navigationController?.back()
                }))
        }
    }
}
