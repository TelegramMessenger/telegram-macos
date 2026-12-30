import ChatCore
import TelegramCore
import SwiftSignalKit
import LockdownDialogs
import InputDataUI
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
            guard let self, self.chatInteraction.peer != nil else { return }
            let interaction = self.chatInteraction
            let analyticsOrigin = messageIds.reduce(interaction.captureAnalyticsContext()) { $0.restricting(peerId: $1.peerId) }
            let analyticsPresentation = analyticsOrigin.beginPresentation()
            defer { analyticsPresentation.end() }
            func finish(_ perform: () -> Void) {
                if let editState = interaction.presentation.interfaceState.editState, messageIds.contains(editState.message.id) {
                    interaction.cancelEditing(true)
                }
                perform()
                interaction.update { $0.withoutSelectionState() }
            }
            if let customChatContents {
                LoomAppUI.ask(L.chat.confirmDeleteMessages1(messageIds.count), title: L.chat.confirmActionUndonable, ok: L.confirm.delete, destructive: true, for: context.window) { [weak self] answer in
                    guard answer.ok, self != nil else { return }
                    finish { customChatContents.deleteMessages(ids: messageIds) }
                }
                return
            }
            run(.messagesToDelete, analyticsOrigin.preservingPresentation(context.engine.chatMessages(messageIds) |> deliverOnMainQueue).start(next: { [weak self] messages in
                guard let self, let peer = interaction.peer else { return }
                let origin = messages.contains(where: { $0.containsSecretMedia }) ? Analytics.shared.unresolvedContext() : messages.reduce(analyticsOrigin) { $0.restricting(peerId: $1.id.peerId) }
                if origin.isExcluded { analyticsOrigin.scope?.exclude() }
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                if messages.isEmpty { interaction.update { $0.withoutSelectionState() }; return }
                guard messages.allSatisfy({ canDeleteMessage($0, account: context.account, chatLocation: self.chatLocation, mode: mode) }) else { return }
                let deletion = MessageDeletion(messages, context: context)
                if !deletion.members.isEmpty {
                    _ = GroupMessageSelection.present(messages.map(EngineMessage.init), members: deletion.members, context: context, for: context.window, analyticsContext: origin, source: morphRegion.map { .region($0) } ?? .automatic) { [weak self] in
                        self?.chatInteraction.update { $0.withoutSelectionState() }
                    }
                } else {
                    confirmMessageDeletion(deletion.question(count: messages.count, in: peer), scope: .baseline, for: context.window, type: deletion.type) { [weak self] type in
                        guard self != nil else { return }
                        finish {
                            Analytics.shared.send(AnalyticsEvents.chatMessageDelete(count: AnalyticsValues.Count(bucketing: messageIds.count), forEveryone: type == .forEveryone))
                            _ = context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: type).start()
                        }
                    }
                }
            }))
        }
    }
}
