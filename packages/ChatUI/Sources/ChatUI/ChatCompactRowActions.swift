import Foundation
import InputDataUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramContext
import ChatModeTypes

protocol ChatCompactActionRow: ChatHistoryMessageRow {
    func allowsReply(_ message: EngineRawMessage) -> Bool
    func allowsEdit(_ message: EngineRawMessage) -> Bool
    func allowsForward(_ message: EngineRawMessage) -> Bool
    func reactAction() -> Bool
    func reactionMenu() -> Signal<PlatformWindow?, NoError>
    func shortcutsMenu() -> Signal<PlatformWindow?, NoError>
}

protocol ChatCompactPassiveRow: ChatCompactActionRow {}

extension ChatCompactPassiveRow {
    func allowsEdit(_ message: EngineRawMessage) -> Bool { false }
    func allowsForward(_ message: EngineRawMessage) -> Bool { false }
    func reactAction() -> Bool { false }

    var historyRowActions: ChatHistoryRowActions {
        compactActions(sending: false, isFailed: false, resend: { _ in })
    }
}

extension ChatCompactActionRow {
    func allowsReply(_ message: EngineRawMessage) -> Bool { isSelectable }
    func allowsEdit(_ message: EngineRawMessage) -> Bool { isSelectable }

    func replyAction() -> Bool {
        guard let message, allowsReply(message), chatInteraction.presentation.canReplyInRestrictedMode else { return false }
        chatInteraction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
        return true
    }

    func reactAction() -> Bool {
        guard let message else { return false }
        return ChatHistoryRowActions.performQuickReaction(for: message, entry: entry, interaction: chatInteraction)
    }

    func reactionMenu() -> Signal<PlatformWindow?, NoError> { menuAdditionView }

    func shortcutsMenu() -> Signal<PlatformWindow?, NoError> { menuSideView }

    func compactActions(sending: Bool, isFailed: Bool, resend: @escaping (EngineMessage.Id) -> Void,
                        menuItems: ((CGFloat, CGPoint) -> Signal<[ContextMenuItem], NoError>)? = nil) -> ChatHistoryRowActions {
        ChatHistoryRowActions(isSelectable: isSelectable, sending: sending, isFailed: isFailed, resendFailed: resend,
            reply: { [weak self] in self?.replyAction() ?? false },
            edit: { [weak self] in
                guard let self, let message = self.message, self.allowsEdit(message),
                      self.chatInteraction.presentation.state == .normal || self.chatInteraction.presentation.state == .editing,
                      canEditMessage(message, chatInteraction: self.chatInteraction, context: self.context) else { return false }
                self.chatInteraction.beginEditingMessage(message)
                return true
            },
            forward: { [weak self] in
                guard let self, let message = self.message, self.allowsForward(message),
                      canForwardMessage(message, chatInteraction: self.chatInteraction) else { return false }
                self.chatInteraction.forwardMessagesObserved([message], analyticsContext: self.chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId), entry: .rowAction)
                return true
            },
            react: { [weak self] in self?.reactAction() ?? false },
            menuItems: menuItems ?? { [weak self] _, point in self?.menuItems(in: point) ?? .single([]) },
            menuAdditionView: { [weak self] in self?.reactionMenu() ?? .single(nil) },
            menuSideView: { [weak self] in self?.shortcutsMenu() ?? .single(nil) },
            menuPresentation: menuPresentation)
    }
}
