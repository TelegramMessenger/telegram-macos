import LoomCore
import Foundation; import LoomUI; import PlatformServices
import TelegramCore
import Postbox
import SwiftSignalKit
import LockdownDialogs
import ChatPeerRules
import InputDataUI
import TelegramContext
import TelegramTheme

extension ChatController {
    func installPeerSafetyActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        let safety = ChatPeerSafety(context.engine, blocked: context.blockedPeersContext)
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
                        self?.run(.report, (chatAsk(L.blockContact.title(peer.compactDisplayTitle), title: L.chat.controllerBlockBot, ok: L.chat.controllerBlockBot, cancel: L.modal.cancel, in: context)
                        |> filter { $0.ok }
                        |> mapToSignal { _ -> Signal<Never, NoError> in
                            return withLoomSpinner(safety.block(peer.id), progress: progress, window: nil)
                        }).start())
                        return
                    }
                    let options: [Value] = [.record(["title": .string(L.blockContact.optionsReport), "editable": .bool(true)]), .record(["title": .string(L.blockContact.optionsDeleteChat), "editable": .bool(true)])]
                    LoomScreens.present("input.options", context: chatInteraction.interactionContext, state: ["promptTitle": .record(["text": .string(L.blockContact.optionsTitle)]), "button": .record(["title": .string(L.blockContact.optionsAction(peer.compactDisplayTitle))]), "description": .string(L.blockContact.title(peer.compactDisplayTitle)), "options": .list(options), "selection": .list([.bool(true), .bool(true)])], window: context.window) { value in
                        guard let result = value.asList, result.count == 2 else { return }
                        let report = result[0] == .bool(true), deleteChat = result[1] == .bool(true)
                        let perform = {
                            let signal = safety.block(peer.id, in: chatInteraction.peerId, report: report, deleteChat: deleteChat)
                            _ = withLoomSpinner(signal, progress: progress, window: context.window).start(completed: {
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
            _ = context.engine.returnFromArchive(peerId, threadId: self?.chatLocation.threadId).start()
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
                    strongSelf.run(.unblock, withLoomSpinner(context.blockedPeersContext.remove(peerId: peer.id), progress: LoomSpinnerBinding.current, window: nil).start())
                }
            }
        }

        chatInteraction.reportBotInvitationSpam = { [weak self] in
            let progress = LoomSpinnerBinding.current
            self?.run(.report, (chatAsk(L.chat.controllerReportThePersonWhoInvitedYouToThisBot, title: L.chat.confirmReportSpamHeader, ok: L.message.contextReport, cancel: L.modal.cancel, in: context)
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
            
            self?.run(.report, (chatAsk(title, title: L.chat.confirmReportSpamHeader, ok: L.message.contextReport, cancel: L.modal.cancel, in: context) |> filter { $0.ok }
            |> mapToSignal { _ in
                return confirmLockdownDestructiveActionSignal(for: context.window, scope: .extended, title: L.chat.confirmReportSpamHeader, information: title, action: L.message.contextReport)
            }
            |> filter { $0 }
            |> mapToSignal { _ in
                return safety.reportSpam(peerId)
                }).start(next: { [weak self] in
                    self?.navigationController?.back()
                }))
        }
    }
}
