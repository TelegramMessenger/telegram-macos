import LoomCore
import LoomAppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import LockdownDialogs
import InputDataUI
import TelegramContext
import TelegramTheme

private extension TelegramEngine {
    func clearArchivedChatStatus(_ id: PeerId) -> Signal<Void, NoError> {
        account.postbox.transaction { transaction in
            transaction.updatePeerCachedData(peerIds: [id]) { _, data in
                func cleared(_ status: PeerStatusSettings?, keepDetails: Bool = false) -> PeerStatusSettings {
                    var result = keepDetails ? status ?? PeerStatusSettings() : PeerStatusSettings(flags: status?.flags ?? [], managingBot: nil)
                    result.flags.subtract([.autoArchived, .canBlock, .canReport])
                    return result
                }
                switch data {
                case let user as CachedUserData: return user.withUpdatedPeerStatusSettings(cleared(user.peerStatusSettings, keepDetails: true))
                case let channel as CachedChannelData: return channel.withUpdatedPeerStatusSettings(cleared(channel.peerStatusSettings))
                case let group as CachedGroupData: return group.withUpdatedPeerStatusSettings(cleared(group.peerStatusSettings))
                default: return data
                }
            }
        }
    }
}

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
            let progress = LoomSpinnerBinding.current
            if let chatInteraction = self?.chatInteraction, let peer = chatInteraction.presentation.mainPeer {
                if peer.isUser || peer.isBot {
                    if peer.isBot, chatInteraction.presentation.peerStatus?.peerStatusSettings?.botInviterId != nil {
                        self?.reportPeerDisposable.set((chatAsk(L.blockContact.title(peer.compactDisplayTitle), title: L.chat.controllerBlockBot, ok: L.chat.controllerBlockBot, cancel: L.modal.cancel, for: context.window)
                        |> filter { $0.ok }
                        |> mapToSignal { _ -> Signal<Never, NoError> in
                            return withLoomSpinner(context.blockedPeersContext.add(peerId: peer.id) |> `catch` { _ in .complete() }, progress: progress, window: nil)
                        }).start())
                        return
                    }
                    let options: [Value] = [.record(["title": .string(L.blockContact.optionsReport), "editable": .bool(true)]), .record(["title": .string(L.blockContact.optionsDeleteChat), "editable": .bool(true)])]
                    LoomScreens.present("input.options", context: chatInteraction.interactionContext, state: ["promptTitle": .record(["text": .string(L.blockContact.optionsTitle)]), "button": .record(["title": .string(L.blockContact.optionsAction(peer.compactDisplayTitle))]), "description": .string(L.blockContact.title(peer.compactDisplayTitle)), "options": .list(options), "selection": .list([.bool(true), .bool(true)])], window: context.window) { value in
                        guard let result = value.asList, result.count == 2 else { return }
                        let report = result[0] == .bool(true), deleteChat = result[1] == .bool(true)
                        let perform = {
                            var signals:[Signal<Never, NoError>] = [context.blockedPeersContext.add(peerId: peer.id) |> `catch` { _ in return .complete() }]
                            if deleteChat {
                                signals.append(context.engine.peers.removePeerChat(peerId: chatInteraction.peerId, reportChatSpam: report) |> ignoreValues)
                            } else if report {
                                signals.append(context.engine.peers.reportPeer(peerId: peer.id) |> ignoreValues)
                            }
                            _ = withLoomSpinner(combineLatest(signals), progress: progress, window: context.window).start(completed: {
                                if deleteChat { context.bindings.rootNavigation().back() }
                            })
                        }
                        if deleteChat {
                            confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: L.confirm.delete, information: peer.compactDisplayTitle, action: L.confirm.delete) { if $0 { perform() } }
                        } else {
                            perform()
                        }
                    }
                } else {
                    chatInteraction.reportSpamAndClose()
                }
               
            }
            
        }

        chatInteraction.unarchive = { [weak self] in
            _ = context.engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .root).start()
            let removeFlagsSignal = context.engine.clearArchivedChatStatus(peerId)
            let unmuteSignal = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: self?.chatLocation.threadId, muteInterval: nil)
            
            _ = combineLatest(unmuteSignal, removeFlagsSignal).start()
        }

        chatInteraction.boostToUnrestrict = { source in
            let progress = LoomSpinnerBinding.current
            let signal: Signal<(Peer, ChannelBoostStatus?, MyBoostStatus?)?, NoError> = context.engine.loadedChatPeer(peerId) |> mapToSignal { value in
                return combineLatest(context.engine.peers.getChannelBoostStatus(peerId: value.id), context.engine.peers.getMyBoostStatus()) |> map {
                    (value, $0, $1)
                }
            }
            _ = withLoomSpinner(signal |> take(1), progress: progress, window: context.window).start(next: { value in
                if let value = value, let boosts = value.1 {
                    LoomScreens.present("boosts.overview", context: context, native: ["peer": value.0, "boosts": boosts, "myStatus": value.2 as Any, "source": source])
                } else {
                    LoomAppUI.info(L.unscoped.unknownError, for: context.window)
                }
            })
        }

        chatInteraction.unblock = { [weak self] in
            if let strongSelf = self {
                let presentation = strongSelf.chatInteraction.presentation
                if let peer = presentation.mainPeer {
                    strongSelf.unblockDisposable.set(withLoomSpinner(context.blockedPeersContext.remove(peerId: peer.id), progress: LoomSpinnerBinding.current, window: nil).start())
                }
            }
        }

        chatInteraction.reportBotInvitationSpam = { [weak self] in
            let progress = LoomSpinnerBinding.current
            self?.reportPeerDisposable.set((chatAsk(L.chat.controllerReportThePersonWhoInvitedYouToThisBot, title: L.chat.confirmReportSpamHeader, ok: L.message.contextReport, cancel: L.modal.cancel, for: context.window)
            |> filter { $0.ok }
            |> mapToSignal { _ in
                return withLoomSpinner(context.engine.peers.reportBotInvitationSpam(botPeerId: peerId), progress: progress, window: context.window)
            }).start(next: { accepted in
                LoomAppUI.toast(accepted ? L.chat.controllerInvitationReported : L.unscoped.unknownError, for: context.window)
            }))
        }

        chatInteraction.reportSpamAndClose = { [weak self] in
            let title: String
            let peer = self?.chatInteraction.peer
            if peer?.isUser == true {
                title = L.chat.confirmReportSpamUser
            } else if peer?.isChannel == true {
                title = L.chat.confirmReportSpamChannel
            } else if peer?.isGroup == true || peer?.isSupergroup == true {
                title = L.chat.confirmReportSpamGroup
            } else {
                title = L.chat.confirmReportSpam
            }
            
            self?.reportPeerDisposable.set((chatAsk(title, title: L.chat.confirmReportSpamHeader, ok: L.message.contextReport, cancel: L.modal.cancel, for: context.window) |> filter { $0.ok }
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
