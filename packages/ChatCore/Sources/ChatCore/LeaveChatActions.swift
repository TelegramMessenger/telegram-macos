import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import LoomUI; import PlatformServices
import TelegramScreenBackend
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatHistoryModel
import InputDataUI
import LockdownDialogs
import LoomCore

public func removeChatInteractively<Context: AccountContextProtocol>(context: Context, peerId:PeerId, threadId: Int64? = nil, deleteGroup: Bool = false, forceRemoveGlobally: Bool = false, offerDeleteForAll: Bool = false) -> Signal<Bool, NoError> {
    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.MainPeer(id: peerId))
        |> deliverOnMainQueue
        |> mapToSignal { mainPeer -> Signal<Bool, NoError> in
            guard let peer = mainPeer?._asPeer() else { return .complete() }
            if offerDeleteForAll, !deleteGroup, threadId == nil, canDeletePeerGloballyAsCreator(peer) {
                return showDeleteForAllDialog(context: context, peer: peer, peerId: peerId)
            }

            let showStandardDialog = {
                showStandardLeaveDialog(context: context, peer: peer, peerId: peerId, threadId: threadId, deleteGroup: deleteGroup, forceRemoveGlobally: forceRemoveGlobally)
            }
            if let channel = peer as? TelegramChannel, case .group = channel.info, channel.flags.contains(.isCreator), !deleteGroup, threadId == nil {
                return leaveGroupAsOwner(context: context, channel: channel, fallback: showStandardDialog)
            }
            return showStandardDialog()
    }
}

private func canDeletePeerGloballyAsCreator(_ peer: Peer) -> Bool {
    if let channel = peer as? TelegramChannel {
        return !channel.isMonoForum && channel.flags.contains(.isCreator) && channel.addressName == nil
    }
    if case .creator? = (peer as? TelegramGroup)?.role { return true }
    return false
}

private func leaveGroupAsOwner<Context: AccountContextProtocol>(context: Context, channel: TelegramChannel, fallback: @escaping () -> Signal<Bool, NoError>) -> Signal<Bool, NoError> {
    let peerId = channel.id
    let adminsSignal: Signal<[RenderedChannelParticipant], NoError> = Signal { subscriber in
        let (disposable, _) = context.peerChannelMemberCategoriesContextsManager.admins(peerId: peerId, updated: { state in
            guard case .ready = state.loadingState else { return }
            subscriber.putNext(state.list)
        })
        return disposable
    }

    return combineLatest(context.engine.peers.getFutureCreatorAfterLeave(peerId: peerId), adminsSignal |> take(1))
        |> deliverOnMainQueue
        |> mapToSignal { futureCreator, admins -> Signal<Bool, NoError> in
            if let futureCreator = futureCreator, let myPeer = context.myPeer {
                let hasOtherAdmins = admins.contains { participant in
                    if case .creator = participant.participant { return false }
                    return participant.peer.id != context.peerId
                }
                return showOwnerLeaveGroupModal(context: context, peer: channel, myPeer: myPeer, futureCreator: futureCreator._asPeer(), hasOtherAdmins: hasOtherAdmins)
            } else {
                return fallback()
            }
        }
}

private let leaveDocument = ChatPresentationDocument("chat.leave")

private func leaveSpec(_ handler: String, _ facts: [String: Value]) -> LoomRecord? {
    leaveDocument.record(handler, facts)
}

private func leavePeerKind(_ peer: Peer, peerId: PeerId) -> String {
    if let channel = peer as? TelegramChannel {
        if case .broadcast = channel.info { return "broadcast" }
        return "megagroup"
    }
    if peer is TelegramGroup { return "group" }
    return peerId.namespace == Namespaces.Peer.SecretChat ? "secret" : "user"
}

private func showDeleteForAllDialog<Context: AccountContextProtocol>(context: Context, peer: Peer, peerId: PeerId) -> Signal<Bool, NoError> {
    let spec = leaveSpec("deleteForAll", ["kind": .string(leavePeerKind(peer, peerId: peerId)), "title": .string(peer.displayTitle)])
    return chatAsk(spec?["text"]?.asString ?? "", ok: spec?["ok"]?.asString, option: spec?["option"]?.asString, destructive: true, in: context)
        |> mapToSignal { answer -> Signal<Bool, NoError> in
            guard answer.ok else {
                return .single(false)
            }
            if answer.checked {
                return removeConfirmedChat(context: context, peer: peer, peerId: peerId, deleteGloballyIfPossible: true)
            }
            if let channel = peer as? TelegramChannel, case .group = channel.info {
                return leaveGroupAsOwner(context: context, channel: channel, fallback: {
                    return removeConfirmedChat(context: context, peer: peer, peerId: peerId, deleteGloballyIfPossible: false)
                })
            }
            return removeConfirmedChat(context: context, peer: peer, peerId: peerId, deleteGloballyIfPossible: false)
        }
}

private func removeConfirmedChat(context: any AccountContextProtocol, peer: Peer, peerId: PeerId, deleteGloballyIfPossible: Bool) -> Signal<Bool, NoError> {
    return context.globalPeerHandler.get()
        |> take(1)
        |> deliverOnMainQueue
        |> mapToSignal { location -> Signal<Bool, NoError> in
            let spec = leaveSpec("confirmDelete", ["name": .string(peer.compactDisplayTitle)])
            return confirmLockdownDestructiveActionSignal(for: context.window, title: spec?["title"]?.asString ?? "", information: spec?["info"]?.asString ?? "", action: spec?["action"]?.asString ?? "") |> map { confirmed in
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
    PendingChatRemovals.get(context).schedule(peerId: peerId, text: text, clear: peerId.namespace != Namespaces.Peer.CloudUser ? nil : {
        context.engine.messages.clearHistoryInteractively(peerId: peerId, threadId: nil, type: deleteGloballyIfPossible ? .forEveryone : .forLocalPeer)
    }, commit: {
        if blockBot { _ = context.setBlocked(peerId).start() }
        return context.engine.peers.removePeerChat(peerId: peerId, reportChatSpam: false, deleteGloballyIfPossible: deleteGloballyIfPossible) |> ignoreValues
    })
}

private func pendingChatRemovalText(peer: Peer, peerId: PeerId, deleteGloballyIfPossible: Bool) -> String {
    leaveDocument.text("removed", [
        "kind": .string(leavePeerKind(peer, peerId: peerId)),
        "monoforum": .bool((peer as? TelegramChannel)?.isMonoForum == true),
        "global": .bool(deleteGloballyIfPossible),
        "bot": .bool(peer.isBot),
    ])
}

private func showOwnerLeaveGroupModal<Context: AccountContextProtocol>(context: Context, peer: TelegramChannel, myPeer: Peer, futureCreator: Peer, hasOtherAdmins: Bool) -> Signal<Bool, NoError> {
    let spec = leaveSpec("ownerLeave", ["title": .string(peer.title), "heir": .string(futureCreator.displayTitle), "hasOtherAdmins": .bool(hasOtherAdmins)])
    let selectTitle = spec?["option"]?.asString ?? ""

    let transfer = ModalAlertData.Header.OwnershipTransferPeers(context: context, from: myPeer, to: futureCreator)
    let question: Signal<ConfirmResult?, NoError> = Signal { subscriber in
        LoomAppUI.ask(spec?["text"]?.asString ?? "", title: spec?["title"]?.asString, ok: spec?["ok"]?.asString, option: selectTitle, destructive: true, transfer: transfer, for: context.window) { answer in
            if !answer.dismissed {
                subscriber.putNext(answer.ok ? (answer.checked ? .thrid : .basic) : nil)
            }
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }

    return question
        |> mapToSignal { result -> Signal<Bool, NoError> in
            switch result {
            case .thrid:
                let participants = Atomic<[PeerId: RenderedChannelParticipant]>(value: [:])
                return LoomPeerPicker.present(window: context.window, context: context, title: selectTitle, status: peer.title, source: .channelOwner(peerId: peer.id, manager: context.peerChannelMemberCategoriesContextsManager, participants: participants), limit: 1)
                    |> deliverOnMainQueue
                    |> mapToSignal { selected -> Signal<Bool, NoError> in
                        guard let selectedPeerId = selected.first else {
                            return .single(false)
                        }

                        if hasOtherAdmins {
                            return transferOwnership(context: context, peerId: peer.id, memberId: selectedPeerId, isGroup: true)
                        } else {
                            var native: [String: Any] = ["peerId": peer.id, "adminId": selectedPeerId]
                            if let participant = participants.with({ $0[selectedPeerId]?.participant }) {
                                native["initialParticipant"] = participant
                            }
                            if let controller = LoomScreens.modal("channel.admin", context: context, native: native) {
                                LoomScreens.present(controller, for: context.window)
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
    return combineLatest(context.engine.loadedChatPeer(peerId), context.engine.loadedChatPeer(memberId))
        |> take(1)
        |> deliverOnMainQueue
        |> mapToSignal { peer, member -> Signal<Bool, NoError> in
            let spec = leaveSpec("transferConfirm", ["channel": .bool(peer.isChannel), "peer": .string(peer.displayTitle), "member": .string(member.displayTitle)])

            return Signal { subscriber in
                let check = MetaDisposable()
                LoomAppUI.ask(spec?["text"]?.asString ?? "", title: spec?["title"]?.asString, ok: spec?["ok"]?.asString, for: context.window) { answer in
                    guard answer.ok else {
                        subscriber.putNext(false)
                        subscriber.putCompletion()
                        return
                    }
                    check.set(pendingToast(context.engine.peers.checkOwnershipTranfserAvailability(memberId: memberId), for: context.window).start(error: { error in
                        if let errorSpec = ownershipTransferErrorSpec(error, isGroup: isGroup), let errorText = errorSpec["text"]?.asString {
                            LoomAppUI.ask(errorText, title: errorSpec["title"]?.asString, ok: errorSpec["ok"]?.asString, cancel: errorSpec["cancel"]?.asString, third: errorSpec["third"]?.asString, for: context.window) { answer in
                                if answer.third {
                                    let reset: () -> Void = { context.bindings.rootNavigation().removeUntil(LoomScreenHost.self) }
                                    reset()
                                    LoomScreens.open("settings.twostep", context: context, native: ["resetRoot": reset], presentation: .push)
                                }
                            }
                        } else {
                            let check: (String) -> Signal<Never, String> = { pwd in
                                context.peerChannelMemberCategoriesContextsManager.transferOwnership(peerId: peerId, memberId: memberId, password: pwd)
                                    |> deliverOnMainQueue |> ignoreValues
                                    |> `catch` { error -> Signal<Never, String> in
                                        if case .invalidPassword = error { return .fail("wrong") }
                                        return .fail(ownershipTransferErrorSpec(error, isGroup: isGroup)?["text"]?.asString ?? "")
                                    } |> afterCompleted {
                                        LoomAppUI.success(for: context.window, seconds: 2.0)
                                        subscriber.putNext(true)
                                        subscriber.putCompletion()
                                    }
                            }
                            LoomScreens.present("input.password", context: context, state: ["promptTitle": .record(["text": .string(spec?["passwordTitle"]?.asString ?? "")]), "description": .string(spec?["passwordDesc"]?.asString ?? "")], native: ["check": check])
                        }
                        subscriber.putNext(false)
                        subscriber.putCompletion()
                    }))
                }

                return check
            }
        }
}

private func ownershipTransferErrorSpec(_ error: ChatOwnershipTransferError, isGroup: Bool) -> LoomRecord? {
    let name = String(describing: error).prefix { $0 != "(" }
    return leaveSpec("transferError", ["error": .string(String(name)), "group": .bool(isGroup)])
}

private func showStandardLeaveDialog(context: any AccountContextProtocol, peer: Peer, peerId: PeerId, threadId: Int64?, deleteGroup: Bool, forceRemoveGlobally: Bool) -> Signal<Bool, NoError> {
    let revokesForBoth = peerId.namespace == Namespaces.Peer.CloudUser && peerId != context.account.peerId && !peer.isBot
        && context.limitConfiguration.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever
    let spec = leaveSpec("standardLeave", [
        "thread": .bool(threadId != nil),
        "saved": .bool(context.peerId == peerId),
        "kind": .string(leavePeerKind(peer, peerId: peerId)),
        "creator": .bool(peer.groupAccess.isCreator),
        "deleteGroup": .bool(deleteGroup),
        "forceGlobal": .bool(forceRemoveGlobally),
        "revokesForBoth": .bool(revokesForBoth),
        "bot": .bool(peer.isBot),
        "title": .string(peer.displayTitle),
        "name": .string(peer.compactDisplayTitle),
    ])

    let verify = chatAsk(spec?["text"]?.asString ?? "", ok: spec?["ok"]?.asString, option: spec?["option"]?.asString, destructive: true, in: context) |> filter { $0.ok }


    return combineLatest(verify, context.globalPeerHandler.get() |> take(1)) |> deliverOnMainQueue |> mapToSignal { result, location -> Signal<Bool, NoError> in
        return confirmLockdownDestructiveActionSignal(for: context.window, title: spec?["lockTitle"]?.asString ?? "", information: spec?["lockInfo"]?.asString ?? "", action: spec?["lockTitle"]?.asString ?? "") |> map { confirmed in
            guard confirmed else { return false }

            if let threadId = threadId {
                _ = context.engine.peers.removeForumChannelThread(id: peerId, threadId: threadId).start()
            } else {
                scheduleChatRemoval(context: context, peer: peer, peerId: peerId, deleteGloballyIfPossible: result.checked || forceRemoveGlobally, blockBot: peer.isBot && result.checked)
            }

            if let threadId, peerId == context.peerId {
                SavedChatControllerRegistry.shared.remove(accountId: context.account.id, peerId: peerId, threadId: threadId)
                return true
            }
            if let threadId, let interaction = ((context.bindings.rootNavigation().controller as? LoomScreenController)?.pageSession as? ChatInterfaceController)?.chatInteraction,
               interaction.chatLocation.peerId == peerId, interaction.presentation.monoforumState != nil {
                if interaction.chatLocation.threadId == threadId {
                    interaction.updateChatLocationThread(nil)
                }
                return true
            }

            switch location {
            case let .peer(id) where threadId == nil && id == peerId:
                context.bindings.rootNavigation().close()
            case let .thread(data) where threadId.map({ data.threadId == $0 }) ?? (data.peerId == peerId):
                context.bindings.rootNavigation().close()
            default:
                break
            }

            return true
        }
    }
}
