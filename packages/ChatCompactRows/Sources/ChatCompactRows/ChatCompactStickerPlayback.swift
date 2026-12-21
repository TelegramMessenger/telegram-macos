import ChatCore
import TelegramCore

extension ChatHistoryMessageRow {
    public var historyMessageEffect: AvailableMessageEffects.MessageEffect? { entry.additionalData.messageEffect }

    public func playHistoryMessageEffect() {
        guard let message else { return }
        chatInteraction.runPremiumScreenEffect(message, isBubbled && isIncoming, false)
    }
}
