import ChatCore
import TelegramCore

extension ChatHistoryMessageRow {
    var historyMessageEffect: AvailableMessageEffects.MessageEffect? { entry.additionalData.messageEffect }

    func playHistoryMessageEffect() {
        guard let message else { return }
        chatInteraction.runPremiumScreenEffect(message, isBubbled && isIncoming, false)
    }
}
