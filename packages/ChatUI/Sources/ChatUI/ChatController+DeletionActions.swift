import ChatCore
import TelegramCore
import Postbox
import SwiftSignalKit
import LockdownDialogs
import InputDataUI
import LoomCore
import ChatModeTypes
import ChatPermissions
import TelegramContext
import TelegramUtils
import AppAnalytics

extension ChatController {

    func installDeletionActions() {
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
                    LoomAppUI.ask(L.chat.confirmDeleteMessages1(messageIds.count), title: L.chat.confirmActionUndonable, ok: L.confirm.delete, destructive: true, for: context.window) { [weak strongSelf] answer in
                        guard answer.ok, let strongSelf else { return }
                        if let editState = strongSelf.chatInteraction.presentation.interfaceState.editState, messageIds.contains(editState.message.id) {
                            strongSelf.chatInteraction.cancelEditing(true)
                        }
                        customChatContents.deleteMessages(ids: messageIds)
                        strongSelf.chatInteraction.update({$0.withoutSelectionState()})
                    }
                    return
                }
                
                if strongSelf.chatInteraction.presentation.reportMode != nil {
                    strongSelf.toggleSelection()
                    return
                }

                strongSelf.run(.messagesToDelete, analyticsOrigin.preservingPresentation(context.engine.chatMessages(messageIds) |> deliverOnMainQueue).start(next: { [weak strongSelf] messages in
                    if let strongSelf = strongSelf, let peer = strongSelf.chatInteraction.peer {
                        let deliveredOrigin = messages.contains(where: { $0.containsSecretMedia }) ? Analytics.shared.unresolvedContext() : messages.reduce(analyticsOrigin) { $0.restricting(peerId: $1.id.peerId) }
                        if deliveredOrigin.isExcluded {
                            analyticsOrigin.scope?.exclude()
                        }
                        let deliveredPresentation = deliveredOrigin.beginPresentation()
                        defer { deliveredPresentation.end() }
                        if messages.isEmpty {
                            strongSelf.chatInteraction.update({$0.withoutSelectionState()})
                            return
                        }
                        
                        if messages.allSatisfy({ canDeleteMessage($0, account: context.account, chatLocation: strongSelf.chatLocation, mode: mode) }) {
                            let deletion = MessageDeletion(messages, context: context)
                            if !deletion.members.isEmpty {
                                if let channel = peer as? TelegramChannel {
                                    let input = GroupMessageSelection(account: context, channel: channel, messages: messages, allPeers: Set(deletion.members), analyticsContext: deliveredOrigin)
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
                                confirmMessageDeletion(deletion.question(count: messages.count, in: peer), scope: .baseline, for: context.window, type: deletion.type) { [weak strongSelf] type in
                                    guard let strongSelf else { return }
                                    if let editingState = strongSelf.chatInteraction.presentation.interfaceState.editState {
                                        if messageIds.contains(editingState.message.id) {
                                            strongSelf.chatInteraction.cancelEditing(true)
                                        }
                                    }
                                    Analytics.shared.send(AnalyticsEvents.chatMessageDelete(count: AnalyticsValues.Count(bucketing: messageIds.count), forEveryone: type == .forEveryone))
                                    _ = context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: type).start()
                                    strongSelf.chatInteraction.update({$0.withoutSelectionState()})
                                }
                            }
                        }
                    }
                }))
            }
        }
    }
}
