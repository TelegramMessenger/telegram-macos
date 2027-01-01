import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramScreenBackend
import TelegramContext
import TelegramUtils
import ChatHistoryModel
import InputDataUI
import LockdownDialogs
import LoomApp

public func removeChatInteractively<Context: AccountContextProtocol>(context: Context, peerId:EnginePeer.Id, threadId: Int64? = nil, deleteGroup: Bool = false, forceRemoveGlobally: Bool = false, offerDeleteForAll: Bool = false) -> Signal<Bool, NoError> {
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

private func canDeletePeerGloballyAsCreator(_ peer: EngineRawPeer) -> Bool {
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
            guard let futureCreator, let myPeer = context.myPeer else { return fallback() }
            let hasOtherAdmins = admins.contains { participant in
                if case .creator = participant.participant { return false }
                return participant.peer.id != context.peerId
            }
            return showOwnerLeaveGroupModal(context: context, peer: channel, myPeer: EnginePeer(myPeer), futureCreator: futureCreator, hasOtherAdmins: hasOtherAdmins)
        }
}

private let leaveDocument = ChatPresentationDocument("chat.leave")

private func leaveSpec(_ handler: String, _ facts: [String: Value]) -> LoomRecord? {
    leaveDocument.record(handler, facts)
}

private func leavePeerKind(_ peer: EngineRawPeer, peerId: EnginePeer.Id) -> String {
    if let channel = peer as? TelegramChannel {
        if case .broadcast = channel.info { return "broadcast" }
        return "megagroup"
    }
    if peer is TelegramGroup { return "group" }
    return peerId.namespace == Namespaces.Peer.SecretChat ? "secret" : "user"
}

private func showDeleteForAllDialog<Context: AccountContextProtocol>(context: Context, peer: EngineRawPeer, peerId: EnginePeer.Id) -> Signal<Bool, NoError> {
    let spec = leaveSpec("deleteForAll", ["kind": .string(leavePeerKind(peer, peerId: peerId)), "title": .string(peer.displayTitle)])
    return chatAsk(spec?["text"]?.asString ?? "", ok: spec?["ok"]?.asString, option: spec?["option"]?.asString, destructive: true, in: context)
        |> mapToSignal { answer -> Signal<Bool, NoError> in
            guard answer.ok else { return .single(false) }
            let remove = { removeConfirmedChat(context: context, peer: peer, peerId: peerId, deleteGloballyIfPossible: answer.checked) }
            if !answer.checked, let channel = peer as? TelegramChannel, case .group = channel.info {
                return leaveGroupAsOwner(context: context, channel: channel, fallback: remove)
            }
            return remove()
        }
}

private func removeConfirmedChat(context: any AccountContextProtocol, peer: EngineRawPeer, peerId: EnginePeer.Id, deleteGloballyIfPossible: Bool) -> Signal<Bool, NoError> {
    let spec = leaveSpec("confirmDelete", ["name": .string(peer.compactDisplayTitle)])
    return confirmLockdownDestructiveActionSignal(for: context.window, title: spec?["title"]?.asString ?? "", information: spec?["info"]?.asString ?? "", action: spec?["action"]?.asString ?? "") |> map { confirmed in
        guard confirmed else { return false }
        scheduleChatRemoval(context: context, peer: peer, peerId: peerId, deleteGloballyIfPossible: deleteGloballyIfPossible)
        if context.openChatLocation?.peerId == peerId { context.bindings.rootNavigation().close() }
        return true
    }
}

private func scheduleChatRemoval(context: any AccountContextProtocol, peer: EngineRawPeer, peerId: EnginePeer.Id, deleteGloballyIfPossible: Bool, blockBot: Bool = false) {
    let text = pendingChatRemovalText(peer: peer, peerId: peerId, deleteGloballyIfPossible: deleteGloballyIfPossible)
    PendingChatRemovals.get(context).schedule(peerId: peerId, text: text, clear: peerId.namespace != Namespaces.Peer.CloudUser ? nil : {
        context.engine.messages.clearHistoryInteractively(peerId: peerId, threadId: nil, type: deleteGloballyIfPossible ? .forEveryone : .forLocalPeer)
    }, commit: {
        if blockBot { _ = context.setBlocked(peerId).start() }
        return context.engine.peers.removePeerChat(peerId: peerId, reportChatSpam: false, deleteGloballyIfPossible: deleteGloballyIfPossible) |> ignoreValues
    })
}

private func pendingChatRemovalText(peer: EngineRawPeer, peerId: EnginePeer.Id, deleteGloballyIfPossible: Bool) -> String {
    leaveDocument.text("removed", [
        "kind": .string(leavePeerKind(peer, peerId: peerId)),
        "monoforum": .bool((peer as? TelegramChannel)?.isMonoForum == true),
        "global": .bool(deleteGloballyIfPossible),
        "bot": .bool(peer.isBot),
    ])
}

private func showOwnerLeaveGroupModal<Context: AccountContextProtocol>(context: Context, peer: TelegramChannel, myPeer: EnginePeer, futureCreator: EnginePeer, hasOtherAdmins: Bool) -> Signal<Bool, NoError> {
    let spec = leaveSpec("ownerLeave", ["title": .string(peer.title), "heir": .string(futureCreator._asPeer().displayTitle), "hasOtherAdmins": .bool(hasOtherAdmins)])
    let selectTitle = spec?["option"]?.asString ?? ""

    let peers = [myPeer, futureCreator], avatars = LoomPeerAvatars.make(account: context.account, placeholderFont: { _ in .avatar(15) })
    avatars.replacePeers(peers.map { $0._asPeer() })
    var ask = spec ?? [:]
    ask["destructive"] = true
    ask["avatars"] = .list(peers.map { .string(LoomPeerAvatars.name($0.id)) })
    ask["transfer"] = .list(peers.map { .record(LoomPeerRecord.name($0)) })
    let question = Signal<LoomAskAnswer, NoError> { subscriber in
        LoomAppUI.ask(spec: .record(ask), images: avatars, for: context.window) { answer in
            subscriber.putNext(answer)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }
    return question |> filter { !$0.dismissed } |> mapToSignal { answer -> Signal<Bool, NoError> in
        guard answer.ok else { return .single(false) }
        guard answer.checked else { return removeConfirmedChat(context: context, peer: peer, peerId: peer.id, deleteGloballyIfPossible: false) }
        let participants = Atomic<[EnginePeer.Id: RenderedChannelParticipant]>(value: [:])
        let source = PeerPickerSource.channelOwner(peerId: peer.id, manager: context.peerChannelMemberCategoriesContextsManager, participants: participants)
        return LoomPeerPicker.present(window: context.window, context: context, title: selectTitle, status: peer.title, source: source, limit: 1)
            |> deliverOnMainQueue
            |> mapToSignal { selected -> Signal<Bool, NoError> in
                guard let member = selected.first else { return .single(false) }
                if hasOtherAdmins { return transferOwnership(context: context, peerId: peer.id, memberId: member, isGroup: true) }
                var native: [String: Any] = ["peerId": peer.id, "adminId": member]
                if let participant = participants.with({ $0[member]?.participant }) { native["initialParticipant"] = participant }
                if let controller = LoomScreens.modal("channel.admin", context: context, native: native) {
                    LoomScreens.present(controller, for: context.window)
                }
                return .single(false)
            }
    }
}

private func transferOwnership<Context: AccountContextProtocol>(context: Context, peerId: EnginePeer.Id, memberId: EnginePeer.Id, isGroup: Bool) -> Signal<Bool, NoError> {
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

private func showStandardLeaveDialog(context: any AccountContextProtocol, peer: EngineRawPeer, peerId: EnginePeer.Id, threadId: Int64?, deleteGroup: Bool, forceRemoveGlobally: Bool) -> Signal<Bool, NoError> {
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
    return verify |> deliverOnMainQueue |> mapToSignal { result -> Signal<Bool, NoError> in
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

            if let location = context.openChatLocation, location.peerId == peerId, threadId == nil || threadId == location.threadId {
                context.bindings.rootNavigation().close()
            }

            return true
        }
    }
}
