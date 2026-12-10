import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import AlertsUI
import LockdownDialogs
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils

extension ChatController {
    func installChatMembershipActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        chatInteraction.showDeleterSetup = { [weak self] control in
            guard let strongSelf = self else {
                return
            }
            if let peer = strongSelf.chatInteraction.peer {
                if !peer.canManageDestructTimer {
                    if let timeout = strongSelf.chatInteraction.presentation.messageSecretTimeout?.timeout?.effectiveValue {
                        switch timeout {
                        case .secondsInDay:
                            tooltip(for: control, text: L.chat.inputAutoDelete1Day)
                        case .secondsInWeek:
                            tooltip(for: control, text: L.chat.inputAutoDelete7Days)
                        default:
                            break
                        }
                    }
                } else {
                    if let modal = LoomScreens.modal("settings.chatautodelete", context: context, state: ["onlyDelete": .bool(true)], native: ["peer": peer]) as? LoomModalController {
                        modal.screen.titleText = L.autoremoveMessages.titleDeleteOnly
                        showModal(with: modal, for: context.window)
                    }
                }
            }
        }

        chatInteraction.toggleNotifications = { [weak self] isMuted in
            guard let self else {
                return
            }
            let peerId = self.chatInteraction.presentation.peer?.associatedPeerId ?? self.chatLocation.peerId
            if isMuted == nil || isMuted == true {
                _ = context.engine.peers.togglePeerMuted(peerId: peerId, threadId: self.chatLocation.threadId).start()
            } else {
                var options:[ModalOptionSet] = []
                
                options.append(ModalOptionSet(title: L.chatList.mute1Hour, selected: false, editable: true))
                options.append(ModalOptionSet(title: L.chatList.mute4Hours, selected: false, editable: true))
                options.append(ModalOptionSet(title: L.chatList.mute8Hours, selected: false, editable: true))
                options.append(ModalOptionSet(title: L.chatList.mute1Day, selected: false, editable: true))
                options.append(ModalOptionSet(title: L.chatList.mute3Days, selected: false, editable: true))
                options.append(ModalOptionSet(title: L.chatList.muteForever, selected: true, editable: true))
                
                let intervals:[Int32] = [60 * 60, 60 * 60 * 4, 60 * 60 * 8, 60 * 60 * 24, 60 * 60 * 24 * 3, Int32.max]
                
                showModal(with: ModalOptionSetController(context: context, options: options, selectOne: true, actionText: (L.chat.inputMute, theme.colors.accent), title: L.peerInfo.notifications, result: { [weak self] result in
                    
                    for (i, option) in result.enumerated() {
                        inner: switch option {
                        case .selected:
                            _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: self?.chatLocation.threadId, muteInterval: intervals[i]).start()
                            break
                        default:
                            break inner
                        }
                    }
                    
                }), for: context.window)
            }
        }

        chatInteraction.removeAndCloseChat = { [weak self] in
            if let strongSelf = self, let window = strongSelf.window {
                confirmLockdownDestructiveAction(for: window, scope: .extended, title: L.confirm.delete, information: strongSelf.chatInteraction.peer?.compactDisplayTitle ?? L.confirm.delete, action: L.confirm.delete) { [weak strongSelf] confirmed in
                    guard confirmed, let strongSelf else { return }
                    _ = showModalProgress(signal: context.engine.peers.removePeerChat(peerId: strongSelf.chatInteraction.peerId, reportChatSpam: false), for: window).start(next: { [weak strongSelf] in
                        strongSelf?.navigationController?.close()
                    })
                }
            }
        }

        chatInteraction.removeChatInteractively = { [weak self] in
            if let strongSelf = self {
                let signal = ChatUIHooks.shared.removeChatInteractively(context, strongSelf.chatInteraction.peerId, strongSelf.chatInteraction.peer?.id) |> filter {$0} |> mapToSignal { _ -> Signal<ChatLocation?, NoError> in
                    return context.globalPeerHandler.get() |> take(1)
                   } |> deliverOnMainQueue
                
                strongSelf.deleteChatDisposable.set(signal.start(next: { [weak strongSelf] location in
                    if location == strongSelf?.chatInteraction.chatLocation {
                        strongSelf?.context.bindings.rootNavigation().close()
                    }
                }))
            }
        }

        chatInteraction.joinChannel = { [weak self] in
            guard let self else { return }
            if self.chatInteraction.hiddenChatsFloor != nil {
                self.releaseHiddenChat()
                return
            }
            let analyticsContext = self.chatInteraction.captureAnalyticsContext()
            joinChannel(context: context, peerId: peerId, analyticsContext: analyticsContext)
        }

        chatInteraction.joinGroupCall = { [weak self] activeCall, joinHash in
            let groupCall = self?.chatInteraction.presentation.groupCall
            var currentActiveCall = groupCall?.activeCall
            var activeCall: CachedChannelData.ActiveCall? = activeCall
            if currentActiveCall == nil {
                activeCall = nil
            }
            if activeCall != currentActiveCall {
                currentActiveCall = activeCall
            } 
            if let activeCall = currentActiveCall {
                let join:(PeerId, Date?, Bool)->Void = { joinAs, _, _ in
                    _ = ChatUIHooks.shared.requestOrJoinGroupCall(context, peerId, joinAs, activeCall, groupCall?.data?.info, joinHash, nil).start(next: { result in
                        switch result {
                        case let .samePeer(callContext):
                            ChatNavigationHooks.shared.applyGroupCallResult(context.sharedContext, callContext)
                            if let joinHash = joinHash {
                                callContext.call.joinAsSpeakerIfNeeded(joinHash)
                            }
                        case let .success(callContext):
                            ChatNavigationHooks.shared.applyGroupCallResult(context.sharedContext, callContext)
                        default:
                            alert(for: context.window, info: L.error.anError)
                        }
                    })
                }
                if groupCall?.data?.info?.isStream == true {
                    join(context.account.peerId, nil, false)
                } else if let callJoinPeerId = groupCall?.callJoinPeerId {
                    join(callJoinPeerId, nil, false)
                } else {
                    ChatNavigationHooks.shared.selectGroupCallJoiner(context, peerId, join)
                }
            } else if let peer = self?.chatInteraction.peer {
                if peer.groupAccess.canMakeVoiceChat {
                    verifyAlert_button(for: context.window, information: L.voiceChat.chatStartNew, ok: L.voiceChat.chatStartNewOK, successHandler: { _ in
                        ChatUIHooks.shared.createVoiceChat(context, peerId)
                    })
                }
            }
        }

        chatInteraction.returnGroup = { [weak self] in
            if let strongSelf = self, let _ = strongSelf.window {
            }
        }

        chatInteraction.openScheduledMessages = { [weak self] in
            self?.openScheduledChat()
        }

        chatInteraction.openBank = { card in
            _ = showModalProgress(signal: context.engine.payments.getBankCardInfo(cardNumber: card), for: context.window).start(next: { info in
                if let info = info {
                    
                    let values: [ValuesSelectorValue<String>] = info.urls.map {
                        return ValuesSelectorValue(localized: $0.title, value: $0.url)
                    }
                    
                    if let modal = ValuesSelectorModalController(values: values, selected: nil, title: info.title, onComplete: { selected in
                        LinkHooks.shared.openExternalLink(selected.value, false)
                    }) { showModal(with: modal, for: context.window) }
                 
                }
            })
        }
    }
}
