import ChatCore
import LoomAppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import LockdownDialogs
import InputDataUI
import LoomCore
import ChatModeTypes
import TelegramContext
import TelegramUtils
import AppAnalytics

private let chatDeleteConfirmDocument = ChatPresentationDocument("chat.delete.confirm", bundle: .module)

extension ChatController {

    func installDeletionActions(chatLocation: @escaping ()->ChatLocation) {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let mode = self.mode
        let customChatContents = chatInteraction.mode.customChatContents
        chatInteraction.deleteMessages = { [weak self] messageIds, morphRegion in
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
                    strongSelf.toggleSelection()
                    return
                }

                strongSelf.messagesActionDisposable.set(analyticsOrigin.preservingPresentation(context.engine.chatMessages(messageIds) |> deliverOnMainQueue).start(next: { [weak strongSelf] messages in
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
                        var _mustDeleteForEveryoneMessage: Bool = true
                        for message in messages {
                            if !canDeleteMessage(message, account: context.account, chatLocation: chatLocation(), mode: mode) {
                                canDelete = false
                            }
                            if !mustDeleteForEveryoneMessage(message) {
                                _mustDeleteForEveryoneMessage = false
                            }
                            let canRevoke = canDeleteForEveryoneMessage(message, context: context)
                            if !canRevoke { canDeleteForEveryone = false }
                            guard let author = message.effectiveAuthor else { continue }
                            let chat = message.peers[message.id.peerId]
                            if canRevoke {
                                if author.id == context.peerId || (context.limitConfiguration.canRemoveIncomingMessagesInPrivateChats && chat is TelegramUser) { continue }
                                if let group = chat as? TelegramGroup {
                                    guard case .member = group.role else { continue }
                                }
                            }
                            allPeers.insert(author.id)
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
                                    let input = GroupMessageSelection(account: context, channel: channel, messages: messages, allPeers: allPeers, analyticsContext: deliveredOrigin)
                                    if let modal = LoomScreens.controller(
                                        "chat.delete_group_messages",
                                        context: context,
                                        native: ["input": input],
                                        onResult: { [weak strongSelf] _ in
                                            strongSelf?.chatInteraction.update({ $0.withoutSelectionState() })
                                        }
                                    ) as? LoomScreenModal {
                                        modal.screen.analyticsContext = input.analyticsOrigin
                                        modal.analyticsContext = input.analyticsOrigin
                                        LoomScreens.present(modal, for: context.window, source: morphRegion.map { .region($0) } ?? .automatic)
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
                                
                                let single = messages.count == 1 ? messages[0] : nil
                                let giveawayUntil = (single?.media.first as? TelegramMediaGiveaway)?.untilDate
                                let suggestedPost = single.flatMap { $0.timestamp > context.timestamp + .secondsInDay ? $0.publishedSuggestedPostMessageAttribute : nil }
                                let raw: Value = .record([
                                    "count": .int(messages.count),
                                    "peerTitle": .string(peer.compactDisplayTitle),
                                    "peerIsUser": .bool(peer.isUser),
                                    "scheduled": .bool(strongSelf.mode == .scheduled),
                                    "canDeleteForEveryone": .bool(canDeleteForEveryone),
                                    "mustDeleteForEveryone": .bool(_mustDeleteForEveryoneMessage),
                                    "giveawayUntil": giveawayUntil.map { .int(Int($0)) } ?? .null,
                                    "suggestedPostCurrency": suggestedPost.map { attr -> Value in
                                        switch attr.currency {
                                        case .ton: return .string("ton")
                                        case .stars: return .string("stars")
                                        }
                                    } ?? .null,
                                ])
                                guard case let .record(confirm)? = chatDeleteConfirmDocument.format(raw),
                                      case let .record(lockdown)? = confirm["lockdown"],
                                      let title = confirm["title"]?.asString, let text = confirm["text"]?.asString, let ok = confirm["ok"]?.asString,
                                      let lockdownTitle = lockdown["title"]?.asString, let forEveryoneInfo = lockdown["forEveryone"]?.asString,
                                      let forMeInfo = lockdown["forMe"]?.asString else { return }
                                LoomAppUI.ask(text, title: title, ok: ok, cancel: confirm["cancel"]?.asString, option: confirm["option"]?.asString, checked: confirm["checked"]?.isTruthy == true, destructive: true, for: context.window) { answer in
                                    guard answer.ok else { return }
                                    let result: ConfirmResult = answer.checked ? .thrid : .basic
                                    let forEveryone = result == .thrid || _mustDeleteForEveryoneMessage
                                    confirmLockdownDestructiveAction(for: context.window, scope: .baseline, title: lockdownTitle, information: forEveryone ? forEveryoneInfo : forMeInfo, action: L.confirm.delete) { confirmed in
                                        if confirmed { delete(result) }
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
