import Cocoa
import TelegramCore
import Localization
import Postbox
import SwiftSignalKit
import TGUIKit
import InAppSettings
import ColorPalette
import ThemeSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import AlertsUI
import LockdownDialogs
import ChatHistoryModel
import InputDataUI

public func removeChatInteractively<Context: AccountContextProtocol>(context: Context, peerId:PeerId, threadId: Int64? = nil, userId: PeerId? = nil, deleteGroup: Bool = false, forceRemoveGlobally: Bool = false, offerDeleteForAll: Bool = false) -> Signal<Bool, NoError> {
    return context.account.postbox.peerView(id: peerId)
        |> take(1)
        |> map { peerViewMainPeer($0) }
        |> filter { $0 != nil }
        |> map { $0! }
        |> deliverOnMainQueue
        |> mapToSignal { peer -> Signal<Bool, NoError> in

            if offerDeleteForAll, !deleteGroup, threadId == nil, canDeletePeerGloballyAsCreator(peer) {
                return showDeleteForAllDialog(context: context, peer: peer, peerId: peerId)
            }

            if let channel = peer as? TelegramChannel, case .group = channel.info, channel.flags.contains(.isCreator), !deleteGroup, threadId == nil {
                return leaveGroupAsOwner(context: context, channel: channel, fallback: {
                    return showStandardLeaveDialog(context: context, peer: peer, peerId: peerId, threadId: threadId, deleteGroup: deleteGroup, forceRemoveGlobally: forceRemoveGlobally)
                })
            }

            return showStandardLeaveDialog(context: context, peer: peer, peerId: peerId, threadId: threadId, deleteGroup: deleteGroup, forceRemoveGlobally: forceRemoveGlobally)
    }
}

private func canDeletePeerGloballyAsCreator(_ peer: Peer) -> Bool {
    if let channel = peer as? TelegramChannel {
        return !channel.isMonoForum && channel.flags.contains(.isCreator) && channel.addressName == nil
    } else if let group = peer as? TelegramGroup, case .creator = group.role {
        return true
    } else {
        return false
    }
}

private func leaveGroupAsOwner<Context: AccountContextProtocol>(context: Context, channel: TelegramChannel, fallback: @escaping () -> Signal<Bool, NoError>) -> Signal<Bool, NoError> {
    let peerId = channel.id
    let adminsSignal: Signal<[RenderedChannelParticipant], NoError> = Signal { subscriber in
        let (disposable, _) = context.peerChannelMemberCategoriesContextsManager.admins(peerId: peerId, updated: { state in
            subscriber.putNext(state.list)
            subscriber.putCompletion()
        })
        return disposable
    }

    return combineLatest(context.engine.peers.getFutureCreatorAfterLeave(peerId: peerId), adminsSignal |> take(1))
        |> deliverOnMainQueue
        |> mapToSignal { futureCreator, admins -> Signal<Bool, NoError> in
            if let futureCreator = futureCreator, let myPeer = context.myPeer {
                let otherAdmins = admins.filter { participant in
                    if participant.peer.id == context.peerId { return false }
                    if case .creator = participant.participant { return false }
                    return true
                }
                let hasOtherAdmins = !otherAdmins.isEmpty
                return showOwnerLeaveGroupModal(context: context, peer: channel, myPeer: myPeer, futureCreator: futureCreator._asPeer(), hasOtherAdmins: hasOtherAdmins)
            } else {
                return fallback()
            }
        }
}

private func showDeleteForAllDialog<Context: AccountContextProtocol>(context: Context, peer: Peer, peerId: PeerId) -> Signal<Bool, NoError> {
    let text: String
    let okTitle: String
    let option: String
    if let channel = peer as? TelegramChannel, case .broadcast = channel.info {
        text = L.peerInfo.confirmLeaveChannel
        okTitle = L.alert.ok
        option = L.leaveChat.actionsDeleteForAllSubscribers
    } else if peer is TelegramChannel {
        text = L.confirm.leaveGroup
        okTitle = L.peerInfo.confirmLeave
        option = L.deleteChat.deleteGroupForAll
    } else {
        text = L.peerInfo.confirmDeleteChat(peer.displayTitle)
        okTitle = L.confirm.delete
        option = L.deleteChat.deleteGroupForAll
    }

    return verifyAlertSignal(for: context.window, information: text, ok: okTitle, option: option, optionIsSelected: false, completeWhenDismissed: true)
        |> mapToSignal { result -> Signal<Bool, NoError> in
            switch result {
            case .thrid:
                return removeConfirmedChat(context: context, peer: peer, peerId: peerId, deleteGloballyIfPossible: true)
            case .basic:
                if let channel = peer as? TelegramChannel, case .group = channel.info {
                    return leaveGroupAsOwner(context: context, channel: channel, fallback: {
                        return removeConfirmedChat(context: context, peer: peer, peerId: peerId, deleteGloballyIfPossible: false)
                    })
                }
                return removeConfirmedChat(context: context, peer: peer, peerId: peerId, deleteGloballyIfPossible: false)
            case .none:
                return .single(false)
            }
        }
}

private func removeConfirmedChat(context: any AccountContextProtocol, peer: Peer, peerId: PeerId, deleteGloballyIfPossible: Bool) -> Signal<Bool, NoError> {
    return context.globalPeerHandler.get()
        |> take(1)
        |> deliverOnMainQueue
        |> mapToSignal { location -> Signal<Bool, NoError> in
            return confirmLockdownDestructiveActionSignal(for: context.window, scope: .extended, title: L.confirm.delete, information: peer.compactDisplayTitle, action: L.confirm.delete) |> map { confirmed in
                guard confirmed else { return false }
                scheduleChatRemoval(context: context, peer: peer, peerId: peerId, deleteGloballyIfPossible: deleteGloballyIfPossible)
                if location?.peerId == peerId {
                    context.bindings.rootNavigation().close()
                }
                return true
            }
        }
}

private func scheduleChatRemoval(context: any AccountContextProtocol, peer: Peer, peerId: PeerId, deleteGloballyIfPossible: Bool, blockBot: Bool = false) {
    let text = pendingChatRemovalText(peer: peer, peerId: peerId, deleteGloballyIfPossible: deleteGloballyIfPossible)
    PendingChatRemovals.get(context).schedule(peerId: peerId, text: text, commit: {
        if blockBot {
            _ = context.blockedPeersContext.add(peerId: peerId).start()
        }
        return context.engine.peers.removePeerChat(peerId: peerId, reportChatSpam: false, deleteGloballyIfPossible: deleteGloballyIfPossible) |> ignoreValues
    })
}

private func pendingChatRemovalText(peer: Peer, peerId: PeerId, deleteGloballyIfPossible: Bool) -> String {
    if let channel = peer as? TelegramChannel {
        if channel.isMonoForum {
            return L.leaveChat.actionsRemovedFromChatList
        }
        switch channel.info {
        case .broadcast:
            return deleteGloballyIfPossible ? L.leaveChat.actionsDeletedChannel : L.leaveChat.actionsLeftChannel
        case .group:
            return deleteGloballyIfPossible ? L.leaveChat.actionsDeletedGroup : L.leaveChat.actionsLeftGroup
        }
    } else if peer is TelegramGroup {
        return deleteGloballyIfPossible ? L.leaveChat.actionsDeletedGroup : L.leaveChat.actionsLeftGroup
    } else if peerId.namespace == Namespaces.Peer.SecretChat {
        return L.leaveChat.actionsSecretChatDeleted
    } else if deleteGloballyIfPossible && !peer.isBot {
        return L.leaveChat.actionsChatDeletedForBothSides
    } else {
        return L.leaveChat.actionsChatDeleted
    }
}

private func showOwnerLeaveGroupModal<Context: AccountContextProtocol>(context: Context, peer: TelegramChannel, myPeer: Peer, futureCreator: Peer, hasOtherAdmins: Bool) -> Signal<Bool, NoError> {
    let title = L.group.leaveTitle(peer.title)
    let info: String
    let optionTitle: String
    let selectTitle: String

    if hasOtherAdmins {
        info = L.group.leaveInfoOwner(futureCreator.displayTitle, peer.title)
        optionTitle = L.group.appointAnotherOwner
        selectTitle = L.group.appointAnotherOwner
    } else {
        info = L.group.leaveInfoAdmin(futureCreator.displayTitle, peer.title)
        optionTitle = L.group.appointAnotherAdmin
        selectTitle = L.group.appointAnotherAdmin
    }

    let header = ModalAlertData.Header(id: "avatar_header", context: context, fromPeer: myPeer, toPeer: futureCreator)

    return verifyAlertSignal(for: context.window, header: title, information: info, ok: L.group.leaveButton, option: optionTitle, optionIsSelected: false, headerItem: header, completeWhenDismissed: true)
        |> mapToSignal { result -> Signal<Bool, NoError> in
            switch result {
            case .thrid:
                return ChatNavigationHooks.shared.selectChannelOwner(context, peer, selectTitle, peer.title)
                    |> deliverOnMainQueue
                    |> mapToSignal { selected -> Signal<Bool, NoError> in
                        guard let (selectedPeerId, participant) = selected else {
                            return .single(false)
                        }

                        if hasOtherAdmins {
                            return transferOwnership(context: context, peerId: peer.id, memberId: selectedPeerId, isGroup: true)
                        } else {
                            var native: [String: Any] = ["peerId": peer.id, "adminId": selectedPeerId]
                            if let participant {
                                native["initialParticipant"] = participant
                            }
                            if let controller = LoomScreens.modal("channel.admin", context: context, native: native) {
                                showModal(with: controller, for: context.window)
                            }
                            return .single(false)
                        }
                    }
            case .basic:
                return removeConfirmedChat(context: context, peer: peer, peerId: peer.id, deleteGloballyIfPossible: false)
            case .none:
                return .single(false)
            }
        }
}

private func transferOwnership<Context: AccountContextProtocol>(context: Context, peerId: PeerId, memberId: PeerId, isGroup: Bool) -> Signal<Bool, NoError> {
    return combineLatest(context.account.postbox.loadedPeerWithId(peerId), context.account.postbox.loadedPeerWithId(memberId))
        |> take(1)
        |> deliverOnMainQueue
        |> mapToSignal { peer, member -> Signal<Bool, NoError> in
            let header: String
            let text: String
            if peer.isChannel {
                header = L.channel.adminTransferOwnershipConfirmChannelTitle
                text = L.channel.adminTransferOwnershipConfirmChannelText(peer.displayTitle, member.displayTitle)
            } else {
                header = L.channel.adminTransferOwnershipConfirmGroupTitle
                text = L.channel.adminTransferOwnershipConfirmGroupText(peer.displayTitle, member.displayTitle)
            }

            return Signal { subscriber in
                verifyAlert_button(for: context.window, header: header, information: text, ok: L.channel.adminTransferOwnershipConfirmOK, successHandler: { _ in
                    _ = showModalProgress(signal: context.engine.peers.checkOwnershipTranfserAvailability(memberId: memberId), for: context.window).start(error: { error in
                        let errorText = getOwnershipTransferErrorText(error, isGroup: isGroup)
                        var install2Fa = false
                        if case .twoStepAuthMissing = error {
                            install2Fa = true
                        }

                        if let errorText = errorText {
                            verifyAlert_button(for: context.window, header: L.channel.transferOwnerErrorTitle, information: errorText, ok: L.modal.ok, cancel: L.modal.cancel, option: install2Fa ? L.channel.transferOwnerErrorEnable2FA : nil, successHandler: { result in
                                if case .thrid = result {
                                    context.bindings.rootNavigation().removeUntil(ChatHistoryUIHooks.shared.emptyChatControllerType())
                                    let presentController: (ViewController, Bool, Bool) -> Void = { controller, isRoot, animated in
                                        let navigation = context.bindings.rootNavigation()
                                        if isRoot {
                                            navigation.removeUntil(ChatHistoryUIHooks.shared.emptyChatControllerType())
                                        }
                                        if !animated {
                                            navigation.stackInsert(controller, at: navigation.stackCount)
                                        } else {
                                            navigation.push(controller)
                                        }
                                    }
                                    LoomScreens.open("settings.twostep", context: context, native: ["presentController": presentController], presentation: .push)
                                }
                            })
                        } else {
                            let password = InputPasswordController(context: context, title: L.channel.adminTransferOwnershipPasswordTitle, desc: L.channel.adminTransferOwnershipPasswordDesc, checker: { pwd in
                                return context.peerChannelMemberCategoriesContextsManager.transferOwnership(peerId: peerId, memberId: memberId, password: pwd)
                                    |> deliverOnMainQueue
                                    |> ignoreValues
                                    |> `catch` { error -> Signal<Never, InputPasswordValueError> in
                                        let errorText = getOwnershipTransferErrorText(error, isGroup: isGroup)
                                        switch error {
                                        case .invalidPassword:
                                            return .fail(.wrong)
                                        default:
                                            if let errorText = errorText {
                                                return .fail(.custom(errorText))
                                            } else {
                                                return .fail(.generic)
                                            }
                                        }
                                    } |> afterCompleted {
                                        _ = showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 2.0)
                                        subscriber.putNext(true)
                                        subscriber.putCompletion()
                                    }
                            })
                            if let password {
                                showModal(with: password, for: context.window)
                            }
                        }
                        subscriber.putNext(false)
                        subscriber.putCompletion()
                    })
                }, cancelHandler: {
                    subscriber.putNext(false)
                    subscriber.putCompletion()
                })

                return EmptyDisposable
            }
        }
}

private func getOwnershipTransferErrorText(_ error: ChatOwnershipTransferError, isGroup: Bool) -> String? {
    switch error {
    case .generic:
        return L.unscoped.unknownError
    case .tooMuchJoined:
        return L.invite.channelsTooMuch
    case .authSessionTooFresh, .twoStepAuthMissing, .twoStepAuthTooFresh:
        return L.channel.transferOwnerErrorText
    case .invalidPassword, .requestPassword:
        return nil
    case .restricted, .userBlocked:
        return isGroup ? L.group.transferOwnerErrorPrivacyRestricted : L.channel.transferOwnerErrorPrivacyRestricted
    case .adminsTooMuch:
        return isGroup ? L.group.transferOwnerErrorAdminsTooMuch : L.channel.transferOwnerErrorAdminsTooMuch
    case .userPublicChannelsTooMuch:
        return L.channel.transferOwnerErrorPublicChannelsTooMuch
    case .limitExceeded:
        return L.login.floodWait
    case .userLocatedGroupsTooMuch:
        return L.group.ownershipTransferErrorLocatedGroupsTooMuch
    }
}

private func showStandardLeaveDialog(context: any AccountContextProtocol, peer: Peer, peerId: PeerId, threadId: Int64?, deleteGroup: Bool, forceRemoveGlobally: Bool) -> Signal<Bool, NoError> {

            let text:String
            var okTitle: String? = nil
            var thridTitle: String? = nil
            var canRemoveGlobally: Bool = false

            if let _ = threadId {
                okTitle = L.confirm.delete
                if context.peerId == peerId {
                    text = L.chat.contextDeleteSaved
                } else {
                    text = L.chat.contextDeleteTopic
                }
            } else {
                if let peer = peer as? TelegramChannel {
                    switch peer.info {
                    case .broadcast:
                        if peer.flags.contains(.isCreator) && deleteGroup {
                            text = L.confirm.deleteAdminedChannel
                            okTitle = L.confirm.delete
                        } else {
                            text = L.peerInfo.confirmLeaveChannel
                        }
                    case .group:
                        if deleteGroup && peer.flags.contains(.isCreator) {
                            text = L.peerInfo.confirmDeleteGroupConfirmation
                            okTitle = L.confirm.delete
                        } else {
                            text = L.confirm.leaveGroup
                            okTitle = L.peerInfo.confirmLeave
                        }
                    }
                } else if let peer = peer as? TelegramGroup {
                    if deleteGroup && peer.groupAccess.isCreator {
                        text = L.peerInfo.confirmDeleteGroupConfirmation
                    } else {
                        text = L.peerInfo.confirmDeleteChat(peer.title)
                    }
                    okTitle = L.confirm.delete
                } else {
                    text = L.peerInfo.confirmDeleteUserChat
                    okTitle = L.confirm.delete
                }

                if peerId.namespace == Namespaces.Peer.CloudUser && peerId != context.account.peerId && !peer.isBot {
                    if context.limitConfiguration.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever {
                        canRemoveGlobally = true
                    }
                }
                if peerId.namespace == Namespaces.Peer.SecretChat {
                    canRemoveGlobally = false
                }

                if canRemoveGlobally {
                    thridTitle = L.chat.messageDeleteForMeAndPerson(peer.displayTitle)
                } else if peer.isBot {
                    thridTitle = L.peerInfo.stopBot
                }

                if peer.groupAccess.isCreator, deleteGroup {
                    canRemoveGlobally = true
                    thridTitle = L.deleteChat.deleteGroupForAll
                }
            }

            if forceRemoveGlobally {
                canRemoveGlobally = false
                thridTitle = nil
            }


            let verify = verifyAlertSignal(for: context.window, information: text, ok: okTitle ?? L.alert.ok, option: thridTitle, optionIsSelected: false, completeWhenDismissed: true) |> filter { $0 != nil }

            return combineLatest(verify, context.globalPeerHandler.get() |> take(1)) |> deliverOnMainQueue |> mapToSignal { result, location -> Signal<Bool, NoError> in
                return confirmLockdownDestructiveActionSignal(for: context.window, scope: .extended, title: okTitle ?? L.confirm.delete, information: peer.compactDisplayTitle + "\n\n" + text, action: okTitle ?? L.confirm.delete) |> map { confirmed in
                    guard confirmed else { return false }

                    if let threadId = threadId {
                        _ = context.engine.peers.removeForumChannelThread(id: peerId, threadId: threadId).start()
                    } else {
                        scheduleChatRemoval(context: context, peer: peer, peerId: peerId, deleteGloballyIfPossible: result == .thrid || forceRemoveGlobally, blockBot: peer.isBot && result == .thrid)
                    }

                    if let threadId = threadId, peerId == context.peerId {
                        SavedChatControllerRegistry.shared.remove(accountId: context.account.id, peerId: peerId, threadId: threadId)
                        return true
                    }

                    if let threadId, let controller = context.bindings.rootNavigation().controller as? ChatControllerKind, controller.chatInteraction.chatLocation.peerId == peerId, controller.chatInteraction.presentation.monoforumState != nil {
                        if controller.chatInteraction.chatLocation.threadId == threadId {
                            controller.chatInteraction.updateChatLocationThread(nil)
                        }
                        return true
                    }

                    switch location {
                    case let .peer(id):
                        if id == peerId {
                            if threadId == nil {
                                context.bindings.rootNavigation().close()
                            }
                        }
                    case let .thread(data):
                        if threadId == nil {
                            if data.peerId == peerId {
                                context.bindings.rootNavigation().close()
                            }
                        } else {
                            if data.threadId == threadId {
                                context.bindings.rootNavigation().close()
                            }
                        }
                    case .none:
                        break
                    }

                    return true
                }
            }
}
