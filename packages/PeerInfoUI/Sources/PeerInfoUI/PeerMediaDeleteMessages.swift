import Foundation
import Cocoa
import SwiftSignalKit
import TelegramCore
import Postbox
import TGUIKit
import TelegramContext
import AlertsUI
import LockdownDialogs
import Localization
import TelegramTheme
import MessageUtils
import InputDataUI

func peerMediaDeleteMessages(context: any AccountContextProtocol, peer: Peer, peerId: PeerId, interactions: any PeerInfoMediaChatInteraction, messageIds: [MessageId], disposable: MetaDisposable) {
                
                let adminsPromise = ValuePromise<[RenderedChannelParticipant]>([])
                _ = context.peerChannelMemberCategoriesContextsManager.admins(peerId: peerId, updated: { membersState in
                    if case .loading = membersState.loadingState, membersState.list.isEmpty {
                        adminsPromise.set([])
                    } else {
                        adminsPromise.set(membersState.list)
                    }
                })
                
                
                disposable.set(combineLatest(queue: .mainQueue(), context.account.postbox.messagesAtIds(messageIds), adminsPromise.get()).start( next:{ [weak interactions] messages, admins in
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
                            interactions.clearSelection()
                            return
                        }
                        
                        
                        if canDelete {
                            let isAdmin = admins.filter({$0.peer.id == messages[0].author?.id}).first != nil
                            if mustManageDeleteMessages(messages, for: peer, account: context.account), let memberId = messages[0].author?.id, !isAdmin {
                                
                                let options:[ModalOptionSet] = [ModalOptionSet(title: L.supergroup.deleteRestrictionDeleteMessage, selected: true, editable: true),
                                                                ModalOptionSet(title: L.supergroup.deleteRestrictionBanUser, selected: false, editable: true),
                                                                ModalOptionSet(title: L.supergroup.deleteRestrictionReportSpam, selected: false, editable: true),
                                                                ModalOptionSet(title: L.supergroup.deleteRestrictionDeleteAllMessages, selected: false, editable: true)]
                                showModal(with: ModalOptionSetController(context: context, options: options, actionText: (L.modal.ok, theme.colors.accent), title: L.supergroup.deleteRestrictionTitle, result: { [weak interactions] result in
                                    confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: L.supergroup.deleteRestrictionTitle, information: peer.compactDisplayTitle + "\n\n" + L.chat.confirmDeleteMessages1(messages.count), action: L.confirm.delete) { [weak interactions] confirmed in
                                        guard confirmed else { return }
                                        var signals:[Signal<Void, NoError>] = []
                                        if result[0] == .selected {
                                            signals.append(context.engine.messages.deleteMessagesInteractively(messageIds: messages.map {$0.id}, type: .forEveryone))
                                        }
                                        if result[1] == .selected {
                                            signals.append(context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: peer.id, memberId: memberId, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max)))
                                        }
                                        if result[2] == .selected {
                                            signals.append(context.engine.peers.reportPeerMessages(messageIds: messageIds, reason: .spam, message: ""))
                                        }
                                        if result[3] == .selected {
                                            signals.append(context.engine.messages.clearAuthorHistory(peerId: peer.id, memberId: memberId))
                                        }
                                    
                                        _ = showModalProgress(signal: combineLatest(signals), for: context.window).start()
                                        interactions?.clearSelection()
                                    }
                                }), for: context.window)
                            } else {
                                let thrid:String? = (canDeleteForEveryone ? peer.isUser ? L.chat.messageDeleteForMeAndPerson(peer.compactDisplayTitle) : L.chat.confirmDeleteMessagesForEveryone : nil)
                                
                                verifyAlert(for: context.window, header: thrid == nil ? L.chat.confirmActionUndonable : L.chat.confirmDeleteMessages1(messages.count), information: thrid == nil ? _mustDeleteForEveryoneMessage ? L.chat.confirmDeleteForEveryone(messages.count) : L.chat.confirmDeleteMessages1(messages.count) : nil, ok: L.confirm.delete, option: thrid, successHandler: { [weak interactions] result in
                                    
                                    guard interactions != nil else {
                                        return
                                    }
                                    let type:InteractiveMessagesDeletionType
                                    switch result {
                                    case .basic:
                                        type = .forLocalPeer
                                    case .thrid:
                                        type = .forEveryone
                                    }
                                    let scope = type == .forEveryone ? L.chat.confirmDeleteScopeForEveryone : L.chat.confirmDeleteScopeForMe
                                    confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: L.chat.confirmDeleteMessages1(messages.count), information: peer.compactDisplayTitle + "\n\n" + scope, action: L.confirm.delete) { [weak interactions] confirmed in
                                        if confirmed {
                                            _ = context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: type).start()
                                            interactions?.clearSelection()
                                        }
                                    }
                                })
                            }
                        }
                    }
                }))
}
