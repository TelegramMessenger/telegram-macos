import ChatCore
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import LockdownDialogs
import TelegramTheme
import ChatModeTypes
import InputDataUI
import LoomCore

func peerMediaDeleteAdmins(_ subscribe: @escaping (@escaping (ChannelMemberListState) -> Void) -> Disposable) -> Signal<[RenderedChannelParticipant], NoError> {
    Signal { subscriber in
        subscribe { state in
            if case .loading = state.loadingState, state.list.isEmpty { return }
            subscriber.putNext(state.list)
            subscriber.putCompletion()
        }
    }
}

func peerMediaDeleteMessages(context: any AccountContextProtocol, peer: Peer, peerId: PeerId, interactions: ChatInteraction, messageIds: [MessageId], disposable: MetaDisposable) {
                let pendingWork = PeerInfoWork.current
                let admins = peerMediaDeleteAdmins { updated in
                    context.peerChannelMemberCategoriesContextsManager.admins(peerId: peerId, updated: updated).0
                }
                
                disposable.set(combineLatest(queue: .mainQueue(), context.engine.profileMessages(messageIds), admins).start( next:{ [weak interactions] messages, admins in
                    if let interactions = interactions {
                        var canDelete:Bool = !messageIds.contains(where: isExpandedSharedMediaMessageId)
                        var canDeleteForEveryone = true
                        var otherCounter:Int32 = 0
                        var _mustDeleteForEveryoneMessage: Bool = true
                        for message in messages {
                            if !canDeleteMessage(message, account: context.account, chatLocation: interactions.chatLocation, mode: .history) || isRichSharedMediaItem(message) {
                                canDelete = false
                            }
                            if !mustDeleteForEveryoneMessage(message) {
                                _mustDeleteForEveryoneMessage = false
                            }
                            if !canDeleteForEveryoneMessage(message, context: context) {
                                canDeleteForEveryone = false
                            } else {
                                if message.effectiveAuthor?.id != context.peerId && !(context.limitConfiguration.canRemoveIncomingMessagesInPrivateChats && message.peers[message.id.peerId] is TelegramUser)  {
                                    if let peer = message.peers[message.id.peerId] as? TelegramGroup {
                                        inner: switch peer.role {
                                        case .member:
                                            otherCounter += 1
                                        default:
                                            break inner
                                        }
                                    } else {
                                        otherCounter += 1
                                    }
                                }
                            }
                        }
                        
                        if otherCounter > 0 || peer.id == context.peerId {
                            canDeleteForEveryone = false
                        }
                        if messages.isEmpty {
                            interactions.update { $0.withoutSelectionState() }
                            return
                        }
                        
                        
                        if canDelete {
                            let isAdmin = admins.filter({$0.peer.id == messages[0].author?.id}).first != nil
                            if mustManageDeleteMessages(messages, for: peer, account: context.account), let memberId = messages[0].author?.id, !isAdmin {
                                
                                let titles = [L.supergroup.deleteRestrictionDeleteMessage, L.supergroup.deleteRestrictionBanUser, L.supergroup.deleteRestrictionReportSpam, L.supergroup.deleteRestrictionDeleteAllMessages]
                                let options = titles.map { Value.record(["title": .string($0), "editable": .bool(true)]) }
                                LoomScreens.present("input.options", context: context, state: ["promptTitle": .record(["text": .string(L.supergroup.deleteRestrictionTitle)]), "button": .record(["title": .string(L.modal.ok)]), "options": .list(options), "selection": .list([.bool(true), .bool(false), .bool(false), .bool(false)])]) { [weak interactions] value in
                                    guard let result = value.asList, result.count == 4 else { return }
                                    confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: L.supergroup.deleteRestrictionTitle, information: peer.compactDisplayTitle + "\n\n" + L.chat.confirmDeleteMessages1(messages.count), action: L.confirm.delete) { [weak interactions] confirmed in
                                        guard confirmed else { return }
                                        var signals:[Signal<Void, NoError>] = []
                                        if result[0] == .bool(true) { signals.append(context.engine.messages.deleteMessagesInteractively(messageIds: messages.map {$0.id}, type: .forEveryone)) }
                                        if result[1] == .bool(true) { signals.append(context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: peer.id, memberId: memberId, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max))) }
                                        if result[2] == .bool(true) { signals.append(context.engine.peers.reportPeerMessages(messageIds: messageIds, reason: .spam, message: "")) }
                                        if result[3] == .bool(true) { signals.append(context.engine.messages.clearAuthorHistory(peerId: peer.id, memberId: memberId)) }
                                        _ = peerInfoWork(combineLatest(signals), work: pendingWork, window: context.window).start()
                                        interactions?.update { $0.withoutSelectionState() }
                                    }
                                }
                            } else {
                                let thrid:String? = (canDeleteForEveryone ? peer.isUser ? L.chat.messageDeleteForMeAndPerson(peer.compactDisplayTitle) : L.chat.confirmDeleteMessagesForEveryone : nil)
                                
                                LoomAppUI.ask(thrid == nil ? _mustDeleteForEveryoneMessage ? L.chat.confirmDeleteForEveryone(messages.count) : L.chat.confirmDeleteMessages1(messages.count) : "", title: thrid == nil ? L.chat.confirmActionUndonable : L.chat.confirmDeleteMessages1(messages.count), ok: L.confirm.delete, option: thrid, checked: true, destructive: true, for: context.window) { [weak interactions] answer in
                                    
                                    guard interactions != nil, answer.ok else {
                                        return
                                    }
                                    let type: InteractiveMessagesDeletionType = answer.checked ? .forEveryone : .forLocalPeer
                                    let scope = type == .forEveryone ? L.chat.confirmDeleteScopeForEveryone : L.chat.confirmDeleteScopeForMe
                                    confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: L.chat.confirmDeleteMessages1(messages.count), information: peer.compactDisplayTitle + "\n\n" + scope, action: L.confirm.delete) { [weak interactions] confirmed in
                                        if confirmed {
                                            _ = context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: type).start()
                                            interactions?.update { $0.withoutSelectionState() }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }))
}
