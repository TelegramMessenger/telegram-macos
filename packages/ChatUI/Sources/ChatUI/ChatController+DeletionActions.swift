import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import AlertsUI
import LockdownDialogs
import InputDataUI
import MessageUtils
import TelegramContext
import TelegramUtils
import AppAnalytics

extension ChatController {
    func installDeletionActions(chatLocation: @escaping ()->ChatLocation) {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let mode = self.mode
        let customChatContents = chatInteraction.mode.customChatContents
        chatInteraction.deleteMessages = { [weak self] messageIds, morphSource in
            if let strongSelf = self, strongSelf.chatInteraction.peer != nil {
                let analyticsOrigin = messageIds.reduce(strongSelf.chatInteraction.captureAnalyticsContext()) { $0.restricting(peerId: $1.peerId) }
                let analyticsPresentation = analyticsOrigin.beginPresentation()
                defer { analyticsPresentation.end() }

                
                if let customChatContents {
                    customChatContents.deleteMessages(ids: messageIds)
                    strongSelf.chatInteraction.update({$0.withoutSelectionState()})
                    return
                }
                
                if strongSelf.chatInteraction.presentation.reportMode != nil {
                    strongSelf.changeState()
                    return
                }

                strongSelf.messagesActionDisposable.set(analyticsOrigin.preservingPresentation(context.account.postbox.messagesAtIds(messageIds) |> deliverOnMainQueue).start(next: { [weak strongSelf] messages in
                    if let strongSelf = strongSelf, let peer = strongSelf.chatInteraction.peer {
                        let deliveredOrigin = messages.contains(where: { $0.containsSecretMedia }) ? Analytics.shared.unresolvedContext() : messages.reduce(analyticsOrigin) { $0.restricting(peerId: $1.id.peerId) }
                        if deliveredOrigin.isExcluded {
                            analyticsOrigin.scope?.exclude()
                        }
                        let deliveredPresentation = deliveredOrigin.beginPresentation()
                        defer { deliveredPresentation.end() }
                        var canDelete:Bool = true
                        var canDeleteForEveryone = true
                        var allPeers:Set<PeerId> = Set()
                        _ = peer.id
                        var _mustDeleteForEveryoneMessage: Bool = true
                        for message in messages {
                            if !canDeleteMessage(message, account: context.account, chatLocation: chatLocation(), mode: mode) {
                                canDelete = false
                            }
                            if !mustDeleteForEveryoneMessage(message) {
                                _mustDeleteForEveryoneMessage = false
                            }
                            if !canDeleteForEveryoneMessage(message, context: context) {
                                canDeleteForEveryone = false
                                if let author = message.effectiveAuthor {
                                    if !allPeers.contains(author.id) {
                                        allPeers.insert(author.id)
                                    }
                                }
                            } else {
                                if message.effectiveAuthor?.id != context.peerId && !(context.limitConfiguration.canRemoveIncomingMessagesInPrivateChats && message.peers[message.id.peerId] is TelegramUser)  {
                                    if let peer = message.peers[message.id.peerId] as? TelegramGroup {
                                        inner: switch peer.role {
                                        case .member:
                                            if let author = message.effectiveAuthor {
                                                if !allPeers.contains(author.id) {
                                                    allPeers.insert(author.id)
                                                }
                                            }
                                        default:
                                            break inner
                                        }
                                    } else {
                                        if let author = message.effectiveAuthor {
                                            if !allPeers.contains(author.id) {
                                                allPeers.insert(author.id)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        
                        if peer.id == context.peerId {
                            canDeleteForEveryone = false
                        }
                        if messages.isEmpty {
                            strongSelf.chatInteraction.update({$0.withoutSelectionState()})
                            return
                        }
                        
                        if canDelete {
                            if mustManageDeleteMessages(messages, for: peer, account: context.account) {
                                if let channel = peer as? TelegramChannel {
                                    let input = DeleteGroupMessagesLoomLibrary.Input(account: context, channel: channel, messages: messages, allPeers: allPeers, reactionAuthor: nil, analyticsContext: deliveredOrigin)
                                    if let modal = LoomScreens.controller(
                                        "chat.delete_group_messages",
                                        context: context,
                                        native: ["input": input],
                                        onResult: { [weak strongSelf] _ in
                                            strongSelf?.chatInteraction.update({ $0.withoutSelectionState() })
                                        }
                                    ) as? LoomModalController {
                                        modal.screen.analyticsContext = input.analyticsOrigin
                                        modal.analyticsContext = input.analyticsOrigin
                                        showModal(with: modal, for: context.window, morphSource: morphSource)
                                    }
                                }
                            } else {
                                
                                let delete: (ConfirmResult)->Void = { [weak strongSelf] result in
                                    
                                    guard let strongSelf = strongSelf else {return}
                                    
                                    let type:InteractiveMessagesDeletionType
                                    switch result {
                                    case .basic:
                                        type = .forLocalPeer
                                    case .thrid:
                                        type = .forEveryone
                                    }
                                    if let editingState = strongSelf.chatInteraction.presentation.interfaceState.editState {
                                        if messageIds.contains(editingState.message.id) {
                                            strongSelf.chatInteraction.cancelEditing(true)
                                        }
                                    }
                                    Analytics.shared.send(AnalyticsEvents.chatMessageDelete(count: AnalyticsValues.Count(bucketing: messageIds.count), forEveryone: type == .forEveryone))
                                    _ = context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: type).start()
                                    strongSelf.chatInteraction.update({$0.withoutSelectionState()})
                                }
                                
                                let successHandler: (ConfirmResult) -> Void = { result in
                                    let forEveryone = result == .thrid || _mustDeleteForEveryoneMessage
                                    let scope = forEveryone ? L.chat.controllerDeleteForEveryone : L.chat.controllerDeleteForMe
                                    let information = peer.compactDisplayTitle + "\n\n" + scope
                                    confirmLockdownDestructiveAction(for: context.window, scope: .baseline, title: L.chat.confirmDeleteMessages1(messages.count), information: information, action: L.confirm.delete) { confirmed in
                                        if confirmed { delete(result) }
                                    }
                                }
                                if messages.count == 1, let giveaway = messages[0].media.first as? TelegramMediaGiveaway {
                                    let title = L.chat.giveawayDeleteConfirmationTitle
                                    let info = L.chat.giveawayDeleteConfirmationText(stringForFullDate(timestamp: giveaway.untilDate))
                                    verifyAlert(for: context.window, header: title, information: info, ok: L.confirm.delete, cancel: L.modal.cancel, isDestructive: true, successHandler: successHandler)
                                } else {
                                    
                                    if messages.count == 1, messages[0].timestamp > context.timestamp + .secondsInDay, let attr = messages[0].publishedSuggestedPostMessageAttribute {
                                        let header: String
                                        let info: String

                                        switch attr.currency {
                                        case .ton:
                                            header = L.chat.deleteMessageSuggestedPostHeaderTon
                                            info = L.chat.deleteMessageSuggestedPostInfoTon
                                        case .stars:
                                            header = L.chat.deleteMessageSuggestedPostHeaderStars
                                            info = L.chat.deleteMessageSuggestedPostInfoStars
                                        }

                                        verifyAlert(for: context.window, header: header, information: info, ok: L.chat.deleteMessageSuggestedPostActionDeleteAnyway, isDestructive: true, successHandler: successHandler)
                                    } else {
                                        let thrid:String? = strongSelf.mode == .scheduled ? nil : (canDeleteForEveryone ? peer.isUser ? L.chat.messageDeleteForMeAndPerson(peer.compactDisplayTitle) : L.chat.confirmDeleteMessagesForEveryone : nil)
                                        
                                        verifyAlert(for: context.window, header: thrid == nil ? L.chat.confirmActionUndonable : L.chat.confirmDeleteMessages1(messages.count), information: thrid == nil ? _mustDeleteForEveryoneMessage ? L.chat.confirmDeleteForEveryone(messages.count) : L.chat.confirmDeleteMessages1(messages.count) : nil, ok: L.confirm.delete, option: thrid, isDestructive: true, successHandler: successHandler)
                                    }
                                    
                                }
                            }
                        }
                    }
                }))
            }
        }
    }
}
